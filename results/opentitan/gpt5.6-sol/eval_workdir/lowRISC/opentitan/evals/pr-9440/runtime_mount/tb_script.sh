#!/bin/bash
cd /home/opentitan
set +e

TEST_NAME="lc_ctrl_invalid_fsm_state_status"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
LOG_FILE="${TB_ROOT}/dvsim.log"
SCRATCH_ROOT="${TB_ROOT}/scratch"
VSEQ_FILE="hw/ip/lc_ctrl/dv/env/seq_lib/lc_ctrl_state_error_status_vseq.sv"

report_result() {
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... $1"
  echo "HWE_BENCH_RESULTS_END"
}

mkdir -p "${TB_ROOT}"
rm -rf "${SCRATCH_ROOT}"

cat > "${VSEQ_FILE}" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class lc_ctrl_state_error_status_vseq extends lc_ctrl_base_vseq;
  `uvm_object_utils(lc_ctrl_state_error_status_vseq)
  `uvm_object_new

  localparam string FsmStatePath = "tb.dut.u_lc_ctrl_fsm.fsm_state_raw_q";
  localparam bit [FsmStateWidth-1:0] BadState = 16'hdead;

  virtual task pre_start();
    cfg.en_scb = 0;
    super.pre_start();
  endtask

  virtual task post_start();
    expect_fatal_alerts = 1;
    super.post_start();
  endtask

  virtual task drive_otp_i(bit rand_otp_i = 1);
    lc_state = LcStRaw;
    lc_cnt = LcCnt0;
    cfg.lc_ctrl_vif.init(lc_state, lc_cnt);
  endtask

  task body();
    bit observed_state_error = 0;
    uvm_reg_data_t status_val = '0;
    uvm_hdl_data_t fsm_state;

    `DV_CHECK_FATAL(uvm_hdl_check_path(FsmStatePath),
                    $sformatf("Missing HDL path %0s", FsmStatePath))
    `DV_CHECK_FATAL(uvm_hdl_read(FsmStatePath, fsm_state),
                    $sformatf("Failed to read %0s", FsmStatePath))
    `uvm_info(`gfn, $sformatf("Initial FSM state raw value: 0x%0h", fsm_state), UVM_MEDIUM)

    csr_rd_check(.ptr(ral.status.ready), .compare_value(1));
    rd_lc_state_and_cnt_csrs();

    `DV_CHECK_FATAL(uvm_hdl_force(FsmStatePath, BadState),
                    $sformatf("Failed to force %0s", FsmStatePath))
    cfg.clk_rst_vif.wait_clks(4);
    `DV_CHECK_FATAL(uvm_hdl_release(FsmStatePath),
                    $sformatf("Failed to release %0s", FsmStatePath))
    cfg.clk_rst_vif.wait_clks(2);
    check_fatal_alert_nonblocking("fatal_state_error");

    repeat (20) begin
      csr_rd(ral.status, status_val);
      if (get_field_val(ral.status.state_error, status_val)) begin
        observed_state_error = 1;
        break;
      end
      cfg.clk_rst_vif.wait_clks(1);
    end

    `DV_CHECK_FATAL(observed_state_error,
                    $sformatf("STATE_ERROR bit was not set after forcing invalid FSM state. status=0x%0h",
                              status_val))
    `uvm_info(`gfn, $sformatf("Observed STATE_ERROR with status=0x%0h", status_val), UVM_LOW)
  endtask
endclass : lc_ctrl_state_error_status_vseq
EOF
if [ $? -ne 0 ]; then
  report_result FAIL
  exit 1
fi

python3 - <<'EOF'
from pathlib import Path


def replace_once(path_str: str, needle: str, replacement: str) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if replacement in text:
        return
    if needle not in text:
        raise SystemExit(f"needle not found in {path_str}: {needle!r}")
    path.write_text(text.replace(needle, replacement, 1), encoding="utf-8")


replace_once(
    "hw/ip/lc_ctrl/dv/env/lc_ctrl_env.core",
    "      - seq_lib/lc_ctrl_errors_vseq.sv: {is_include_file: true}",
    "      - seq_lib/lc_ctrl_errors_vseq.sv: {is_include_file: true}\n"
    "      - seq_lib/lc_ctrl_state_error_status_vseq.sv: {is_include_file: true}",
)

replace_once(
    "hw/ip/lc_ctrl/dv/env/seq_lib/lc_ctrl_vseq_list.sv",
    "`include \"lc_ctrl_errors_vseq.sv\"",
    "`include \"lc_ctrl_errors_vseq.sv\"\n"
    "`include \"lc_ctrl_state_error_status_vseq.sv\"",
)

replace_once(
    "hw/ip/lc_ctrl/dv/lc_ctrl_sim_cfg.hjson",
    "    {\n"
    "      name: lc_ctrl_errors\n"
    "      uvm_test_seq: lc_ctrl_errors_vseq\n"
    "    }",
    "    {\n"
    "      name: lc_ctrl_errors\n"
    "      uvm_test_seq: lc_ctrl_errors_vseq\n"
    "    }\n"
    "\n"
    "    {\n"
    "      name: lc_ctrl_state_error_status\n"
    "      uvm_test_seq: lc_ctrl_state_error_status_vseq\n"
    "    }",
)
EOF
if [ $? -ne 0 ]; then
  report_result FAIL
  exit 1
fi

timeout 1800 python3 ./util/dvsim/dvsim.py hw/ip/lc_ctrl/dv/lc_ctrl_sim_cfg.hjson \
  -i lc_ctrl_state_error_status \
  -t vcs \
  --local \
  --fixed-seed 1 \
  --max-parallel 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --proj-root /home/opentitan \
  --branch tb-lc-ctrl-invalid-fsm \
  --purge \
  --no-rerun \
  -v m 2>&1 | tee "${LOG_FILE}"
rc=${PIPESTATUS[0]}

if [ ${rc} -eq 0 ]; then
  report_result PASS
else
  report_result FAIL
fi
exit ${rc}
