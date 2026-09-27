#!/bin/bash
set -u
set -o pipefail
set +e

cd /home/opentitan || exit 1

TEST_NAME="spi_device_page_program_upload"
WORK_ROOT="/home/opentitan/.tb_spi_device_page_program_upload"
SCRATCH_ROOT="${WORK_ROOT}/scratch"
DVSIM_STDOUT="${WORK_ROOT}/dvsim.stdout"

rm -rf "${WORK_ROOT}"
mkdir -p "${WORK_ROOT}"

python3 - <<'PY'
from pathlib import Path

sw_path = Path("/home/opentitan/hw/ip/spi_device/pre_dv/program/prog_passthrough_sw.sv")
host_path = Path("/home/opentitan/hw/ip/spi_device/pre_dv/program/prog_passthrough_host.sv")

sw_text = sw_path.read_text()
host_text = host_path.read_text()

sw_old_1 = """    if (opcode != spi_device_pkg::CmdChipErase) begin
      $display(\"SW: Unexpected Command: %2Xh / EXP(%2Xh)\",
        opcode,
        spi_device_pkg::CmdChipErase);
    end
"""
sw_new_1 = """    if (opcode != spi_device_pkg::CmdChipErase) begin
      $fatal(1, \"SW: Unexpected Command: %2Xh / EXP(%2Xh)\",
        opcode,
        spi_device_pkg::CmdChipErase);
    end
"""

sw_old_2 = """    if (opcode != spi_device_pkg::CmdPageProgram) begin
      $display(\"SW: Unexpected Command: %2Xh / EXP(%2Xh)\",
        opcode,
        spi_device_pkg::CmdChipErase);
    end
"""
sw_new_2 = """    if (opcode != spi_device_pkg::CmdPageProgram) begin
      $fatal(1, \"SW: Unexpected Command: %2Xh / EXP(%2Xh)\",
        opcode,
        spi_device_pkg::CmdPageProgram);
    end
"""

host_old = """  static task test_upload(output bit pass);
    SpiTransProgram trans;
    // Sequence
"""
host_new = """  static task test_upload(output bit pass);
    SpiTransProgram trans;
    // Sequence

    pass = 1'b 1;
"""


def patch_once(text: str, old: str, new: str, path: Path) -> str:
    if old in text:
        return text.replace(old, new, 1)
    if new in text:
        return text
    raise SystemExit(f"Failed to patch {path}")


sw_text = patch_once(sw_text, sw_old_1, sw_new_1, sw_path)
sw_text = patch_once(sw_text, sw_old_2, sw_new_2, sw_path)
host_text = patch_once(host_text, host_old, host_new, host_path)

sw_path.write_text(sw_text)
host_path.write_text(host_text)
PY
patch_rc=$?

if [ "${patch_rc}" -ne 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "${patch_rc}"
fi

timeout 1800 python3 ./util/dvsim/dvsim.py \
  hw/ip/spi_device/pre_dv/spid_passthrough_sim_cfg.hjson \
  -i spid_passthrough_upload \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --purge 2>&1 | tee "${DVSIM_STDOUT}"
rc=${PIPESTATUS[0]}

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
