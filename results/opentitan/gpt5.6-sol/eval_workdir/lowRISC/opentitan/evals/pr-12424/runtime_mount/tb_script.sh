#!/bin/bash
cd /home/opentitan
set -euo pipefail

TEST_NAME="chip_sw_spi_device_jedec_hw_rev"
WORK_ROOT="/home/opentitan/.tb_spi_device_jedec_hw_rev"
SIM_ROOT="/home/opentitan/scratch/HEAD/chip_earlgrey_asic-sim-vcs"
RUN_DIR="${WORK_ROOT}/run"
BUILD_LOG="${WORK_ROOT}/build.log"
MESON_LOG="${WORK_ROOT}/meson_init.log"
SW_BUILD_LOG="${WORK_ROOT}/sw_build.log"
SIM_LOG="${WORK_ROOT}/sim.log"

source /etc/opentitan_tools_path.sh || true

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

apply_runtime_patch() {
  rm -f sw/device/tests/sim_dv/spi_device_jedec_hw_rev_test.c
  python - <<'PY'
from pathlib import Path

chip_cfg = Path("hw/top_earlgrey/dv/chip_sim_cfg.hjson")
text = chip_cfg.read_text(encoding="utf-8")
needle = """    {
      name: chip_sw_spi_device_tx_rx
      uvm_test_seq: chip_sw_spi_tx_rx_vseq
      sw_images: ["sw/device/tests/spi_tx_rx_test:1"]
      en_run_modes: ["sw_test_mode_test_rom"]
    }
"""
insert = needle + """    {
      name: chip_sw_spi_device_jedec_hw_rev
      uvm_test_seq: chip_sw_base_vseq
      sw_images: ["sw/device/tests/spi_device_jedec_hw_rev_test:1"]
      en_run_modes: ["sw_test_mode_test_rom"]
      run_opts: ["+sw_test_timeout_ns=5_000_000"]
    }
"""
if "chip_sw_spi_device_jedec_hw_rev" not in text:
    if needle not in text:
        raise SystemExit("chip_sim_cfg insertion point not found")
    chip_cfg.write_text(text.replace(needle, insert, 1), encoding="utf-8")

meson = Path("sw/device/tests/sim_dv/meson.build")
text = meson.read_text(encoding="utf-8")
needle = """sw_tests += {
  'spi_tx_rx_test': {
    'library': spi_tx_rx_test_lib,
  }
}
"""
insert = needle + """
spi_device_jedec_hw_rev_test_lib = declare_dependency(
  link_with: static_library(
    'spi_device_jedec_hw_rev_test_lib',
    sources: [
      hw_ip_spi_device_reg_h,
      'spi_device_jedec_hw_rev_test.c',
    ],
    dependencies: [
      sw_lib_dif_lc_ctrl,
      sw_lib_mmio,
      sw_lib_runtime_log,
      sw_lib_testing_test_status,
      sw_silicon_creator_lib_driver_spi_device,
      top_earlgrey,
    ],
  ),
)
sw_tests += {
  'spi_device_jedec_hw_rev_test': {
    'library': spi_device_jedec_hw_rev_test_lib,
  }
}
"""
if "spi_device_jedec_hw_rev_test_lib" not in text:
    if needle not in text:
        raise SystemExit("meson insertion point not found")
    meson.write_text(text.replace(needle, insert, 1), encoding="utf-8")

Path("sw/device/tests/sim_dv/spi_device_jedec_hw_rev_test.c").write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

#include "sw/device/lib/base/bitfield.h"
#include "sw/device/lib/base/mmio.h"
#include "sw/device/lib/dif/dif_lc_ctrl.h"
#include "sw/device/lib/runtime/log.h"
#include "sw/device/lib/testing/test_framework/check.h"
#include "sw/device/lib/testing/test_framework/ottf_main.h"
#include "sw/device/silicon_creator/lib/drivers/spi_device.h"

#include "hw/top_earlgrey/sw/autogen/top_earlgrey.h"
#include "spi_device_regs.h"

const test_config_t kTestConfig = {
  .enable_concurrency = false,
};

bool test_main(void) {
  dif_lc_ctrl_t lc_ctrl;
  CHECK_DIF_OK(dif_lc_ctrl_init(
      mmio_region_from_addr(TOP_EARLGREY_LC_CTRL_BASE_ADDR), &lc_ctrl));

  dif_lc_ctrl_hw_rev_t hw_rev;
  CHECK_DIF_OK(dif_lc_ctrl_get_hw_rev(&lc_ctrl, &hw_rev));

  LOG_INFO("Observed LC HW revision chip_gen=%u chip_rev=%u", hw_rev.chip_gen,
           hw_rev.chip_rev);

  spi_device_init();

  mmio_region_t spi_device =
      mmio_region_from_addr(TOP_EARLGREY_SPI_DEVICE_BASE_ADDR);
  uint32_t jedec_id =
      mmio_region_read32(spi_device, SPI_DEVICE_JEDEC_ID_REG_OFFSET);
  uint32_t chip_rev =
      bitfield_field32_read(jedec_id, SPI_DEVICE_DEV_ID_CHIP_REV_FIELD);
  uint32_t chip_gen =
      bitfield_field32_read(jedec_id, SPI_DEVICE_DEV_ID_CHIP_GEN_FIELD);

  uint32_t exp_chip_rev =
      hw_rev.chip_rev & SPI_DEVICE_DEV_ID_CHIP_REV_FIELD.mask;
  uint32_t exp_chip_gen =
      hw_rev.chip_gen & SPI_DEVICE_DEV_ID_CHIP_GEN_FIELD.mask;

  LOG_INFO("Observed JEDEC register 0x%08x chip_gen=%u chip_rev=%u", jedec_id,
           chip_gen, chip_rev);

  CHECK(chip_rev == exp_chip_rev,
        "JEDEC chip_rev mismatch: expected %u observed %u", exp_chip_rev,
        chip_rev);
  CHECK(chip_gen == exp_chip_gen,
        "JEDEC chip_gen mismatch: expected %u observed %u", exp_chip_gen,
        chip_gen);

  return true;
}
""",
    encoding="utf-8",
)
PY
}

rm -rf "${WORK_ROOT}" "${SIM_ROOT}"
mkdir -p "${WORK_ROOT}"

# Keep the repo-side requirements file normalized in case prepare did not run.
sed -i -e '/^types-dataclasses$/d' -e '/^types-pkg_resources$/d' python-requirements.txt

apply_runtime_patch

if ! timeout 1800s python ./util/dvsim/dvsim.py hw/top_earlgrey/dv/chip_sim_cfg.hjson \
    -i "${TEST_NAME}" \
    -t vcs \
    --build-only \
    --fixed-seed 1 \
    > "${BUILD_LOG}" 2>&1; then
  cat "${BUILD_LOG}"
  emit_result "FAIL"
  exit 1
fi

if ! env BUILD_ROOT="${SIM_ROOT}" ./meson_init.sh > "${MESON_LOG}" 2>&1; then
  cat "${MESON_LOG}"
  emit_result "FAIL"
  exit 1
fi

if ! ninja -C "${SIM_ROOT}/build-out" \
    sw/device/lib/testing/test_rom/test_rom_export_sim_dv \
    sw/device/tests/spi_device_jedec_hw_rev_test_export_sim_dv \
    > "${SW_BUILD_LOG}" 2>&1; then
  cat "${SW_BUILD_LOG}"
  emit_result "FAIL"
  exit 1
fi

rm -rf "${RUN_DIR}"
mkdir -p "${RUN_DIR}"
python ./util/design/gen-otp-img.py --img-cfg ./hw/ip/otp_ctrl/data/otp_ctrl_img_raw.hjson --out "${RUN_DIR}/otp_ctrl_img_raw.vmem" --quiet --img-seed 1
python ./util/design/gen-otp-img.py --img-cfg ./hw/ip/otp_ctrl/data/otp_ctrl_img_dev.hjson --out "${RUN_DIR}/otp_ctrl_img_dev.vmem" --quiet --img-seed 1
python ./util/design/gen-otp-img.py --img-cfg ./hw/ip/otp_ctrl/data/otp_ctrl_img_rma.hjson --out "${RUN_DIR}/otp_ctrl_img_rma.vmem" --quiet --img-seed 1

set +e
(
  export dv_root=/home/opentitan/hw/dv
  export proj_root=/home/opentitan
  export SIMULATOR=vcs
  export WAVES=none
  export GUI=0
  export TB_TOP=tb
  cd "${RUN_DIR}"
  timeout 1800s "${SIM_ROOT}/default/simv" \
    +sw_test_timeout_ns=5_000_000 \
    +sw_build_bin_dir="${SIM_ROOT}/build-bin" \
    +sw_build_device=sim_dv \
    +sw_images=sw/device/tests/spi_device_jedec_hw_rev_test:1,sw/device/lib/testing/test_rom/test_rom:0 \
    +UVM_NO_RELNOTES \
    +UVM_VERBOSITY=UVM_LOW \
    +prim_cdc_rand_delay_mode=disable \
    +disable_assert_final_checks \
    -licqueue -ucli -do /home/opentitan/hw/dv/tools/sim.tcl \
    +ntb_random_seed=1 \
    -assert nopostproc \
    +UVM_TESTNAME=chip_base_test \
    +UVM_TEST_SEQ=chip_sw_base_vseq \
    > "${SIM_LOG}" 2>&1
)
sim_rc=$?
set -e

if [[ ${sim_rc} -eq 124 ]]; then
  cat "${SIM_LOG}"
  emit_result "FAIL"
  exit 1
fi

if grep -q "CHECK-fail: JEDEC chip_rev mismatch: expected 1 observed 0" "${SIM_LOG}"; then
  emit_result "FAIL"
  exit 1
fi

if grep -q "==== SW TEST PASSED ====" "${SIM_LOG}" && \
   grep -q "Observed JEDEC register .*chip_gen=1 chip_rev=1" "${SIM_LOG}"; then
  emit_result "PASS"
  exit 0
fi

cat "${SIM_LOG}"
emit_result "FAIL"
exit 1
