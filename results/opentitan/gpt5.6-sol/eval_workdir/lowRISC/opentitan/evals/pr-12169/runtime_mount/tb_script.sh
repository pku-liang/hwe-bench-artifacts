#!/bin/bash
set -u -o pipefail

cd /home/opentitan

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  source /etc/opentitan_tools_path.sh
fi

TEST_NAME="flash_ctrl_rma_ack_hold"
VSEQ_FILE="hw/ip/flash_ctrl/dv/env/seq_lib/${TEST_NAME}_vseq.sv"
VSEQ_LIST="hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_vseq_list.sv"
ENV_CORE="hw/ip/flash_ctrl/dv/env/flash_ctrl_env.core"

report_result_and_exit() {
  local status="$1"
  local rc="$2"

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
  exit "${rc}"
}

ST_RMA_RSP_VALUE="$(sed -n "s/^[[:space:]]*StRmaRsp[[:space:]]*=[[:space:]]*\\([^,]*\\),/\\1/p" \
  hw/ip/flash_ctrl/rtl/flash_ctrl_lcmgr.sv | head -n1)"

if [[ -z "${ST_RMA_RSP_VALUE}" ]]; then
  report_result_and_exit "FAIL" 1
fi

cat > "${VSEQ_FILE}" <<EOF
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class ${TEST_NAME}_vseq extends flash_ctrl_base_vseq;
  \`uvm_object_utils(${TEST_NAME}_vseq)
  \`uvm_object_new

  localparam logic [10:0] StRmaRspValue = ${ST_RMA_RSP_VALUE};

  virtual task body();
    string lcmgr_state_path = "tb.dut.u_flash_hw_if.state_q";
    string lcmgr_state_raw_path = "tb.dut.u_flash_hw_if.u_state_regs.state_o";
    int ack_high_cycles = 0;
    bit ack_seen = 0;

    \`uvm_info(\`gfn, "FLASH_CTRL_RMA_ACK_HOLD", UVM_LOW)

    cfg.clk_rst_vif.wait_clks(10);
    cfg.flash_ctrl_vif.rma_seed = 32'h1badc0de;
    cfg.flash_ctrl_vif.rma_req = lc_ctrl_pkg::On;

    if (!uvm_hdl_deposit(lcmgr_state_path, StRmaRspValue)) begin
      \`uvm_fatal(\`gfn, \$sformatf("Failed to deposit %s", lcmgr_state_path))
    end
    if (!uvm_hdl_deposit(lcmgr_state_raw_path, StRmaRspValue)) begin
      \`uvm_fatal(\`gfn, \$sformatf("Failed to deposit %s", lcmgr_state_raw_path))
    end

    repeat (20) begin
      cfg.clk_rst_vif.wait_clks(1);
      if (cfg.flash_ctrl_vif.rma_ack == lc_ctrl_pkg::On) begin
        ack_seen = 1;
        break;
      end
    end

    if (!ack_seen) begin
      \`uvm_fatal(\`gfn, "RMA ACK did not rise after depositing StRmaRsp")
    end

    repeat (10) begin
      if (cfg.flash_ctrl_vif.rma_ack == lc_ctrl_pkg::On) begin
        ack_high_cycles++;
      end
      cfg.clk_rst_vif.wait_clks(1);
    end

    \`uvm_info(\`gfn, \$sformatf("Observed RMA ACK high for %0d / 10 cycles", ack_high_cycles),
               UVM_LOW)
    if (ack_high_cycles < 10) begin
      \`uvm_error(\`gfn, \$sformatf("RMA ACK was not held high long enough: %0d / 10 cycles",
                                   ack_high_cycles))
    end
  endtask
endclass
EOF

if ! grep -q "${TEST_NAME}_vseq" "${VSEQ_LIST}"; then
  printf '%s\n' "\`include \"${TEST_NAME}_vseq.sv\"" >> "${VSEQ_LIST}"
fi

python - <<'PY'
from pathlib import Path

path = Path("hw/ip/flash_ctrl/dv/env/flash_ctrl_env.core")
text = path.read_text(encoding="utf-8")
needle = "      - seq_lib/flash_ctrl_vseq_list.sv: {is_include_file: true}\n"
insert = needle + "      - seq_lib/flash_ctrl_rma_ack_hold_vseq.sv: {is_include_file: true}\n"
if "seq_lib/flash_ctrl_rma_ack_hold_vseq.sv" not in text:
    text = text.replace(needle, insert)
    path.write_text(text, encoding="utf-8")
PY

rm -rf scratch/HEAD/flash_ctrl_wrapper-sim-vcs

timeout 1800 ./util/dvsim/dvsim.py \
  hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson \
  -i flash_ctrl_smoke \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --run-opts +UVM_TEST_SEQ=${TEST_NAME}_vseq
rc=$?

if [[ ${rc} -eq 0 ]]; then
  report_result_and_exit "PASS" 0
else
  report_result_and_exit "FAIL" "${rc}"
fi
