#!/bin/bash
cd /home/opentitan
set +e
set -o pipefail

source /etc/opentitan_tools_path.sh >/dev/null 2>&1 || true

TEST_NAME="spi_device_tpm_invalid_locality"
TEST_STATUS="FAIL"

report_result() {
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${TEST_STATUS}"
  echo "HWE_BENCH_RESULTS_END"
}
trap report_result EXIT

TB_ROOT=/home/opentitan/.tb_spi_device_invalid_locality
RUN_LOG="$TB_ROOT/dvsim.log"
mkdir -p "$TB_ROOT"

cat > /home/opentitan/hw/ip/spi_device/dv/env/seq_lib/spi_device_tpm_write_vseq.sv <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class spi_device_tpm_write_vseq extends spi_device_tpm_base_vseq;
  `uvm_object_utils(spi_device_tpm_write_vseq)
  `uvm_object_new

  localparam uint TpmReadSize = 4;

  virtual task body();
    bit [23:0] invalid_addr;
    bit [7:0] returned_bytes[$];
    bit [31:0] intr_state;
    bit [31:0] tpm_status;

    spi_device_init();
    tpm_init();
    tpm_configure_locality();
    cfg.clk_rst_vif.wait_clks(20);

    invalid_addr = get_tpm_addr(MAX_TPM_LOCALITY, TPM_STS_OFFSET);
    spi_host_xfer_tpm_item(.write(0), .tpm_size(TpmReadSize), .addr(invalid_addr),
                           .payload_q(returned_bytes));

    `DV_CHECK_EQ_FATAL(returned_bytes.size(), TpmReadSize)
    foreach (returned_bytes[i]) begin
      `DV_CHECK_CASE_EQ(returned_bytes[i], 8'hFF)
    end

    cfg.clk_rst_vif.wait_clks(50);

    csr_rd(.ptr(ral.intr_state), .value(intr_state));
    `DV_CHECK_CASE_EQ(get_field_val(ral.intr_state.tpm_header_not_empty, intr_state), 0)

    csr_rd(.ptr(ral.tpm_status), .value(tpm_status));
    `DV_CHECK_CASE_EQ(get_field_val(ral.tpm_status.cmdaddr_notempty, tpm_status), 0)
    `DV_CHECK_CASE_EQ(get_field_val(ral.tpm_status.wrfifo_depth, tpm_status), 0)
  endtask : body

endclass : spi_device_tpm_write_vseq
EOF

python - <<'PY'
from pathlib import Path

updates = {
    Path("/home/opentitan/hw/dv/sv/spi_agent/spi_host_driver.sv"): (
        "`DV_CHECK(tpm_rsp inside {TPM_WAIT, TPM_START})",
        "`DV_CHECK(tpm_rsp inside {TPM_WAIT, TPM_START, '1})",
    ),
    Path("/home/opentitan/hw/dv/sv/spi_agent/spi_monitor.sv"): (
        "`DV_CHECK(tpm_rsp inside {TPM_WAIT, TPM_START})",
        "`DV_CHECK(tpm_rsp inside {TPM_WAIT, TPM_START, '1})",
    ),
}

for path, (needle, replacement) in updates.items():
    text = path.read_text(encoding="utf-8")
    if replacement in text:
        continue
    if needle not in text:
        raise SystemExit(f"Failed to patch {path}")
    path.write_text(text.replace(needle, replacement, 1), encoding="utf-8")
PY
patch_rc=$?
if [[ $patch_rc -ne 0 ]]; then
  exit $patch_rc
fi

timeout 1800 ./util/dvsim/dvsim.py hw/ip/spi_device/dv/spi_device_sim_cfg.hjson \
  -i spi_device_tpm_write \
  -t vcs \
  -sr "$TB_ROOT/scratch" \
  --build-seed 1 \
  --fixed-seed 1 \
  -r 1 \
  --purge 2>&1 | tee "$RUN_LOG"
rc=${PIPESTATUS[0]}

if [[ $rc -eq 0 ]]; then
  TEST_STATUS="PASS"
fi
exit $rc
