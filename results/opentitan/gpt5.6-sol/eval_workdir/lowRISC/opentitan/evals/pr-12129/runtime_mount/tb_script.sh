#!/bin/bash
set -uo pipefail

TEST_NAME="pwrmgr_main_pd_glitch_alert"
SCRATCH_ROOT="/home/opentitan/.tb_${TEST_NAME}"
DV_LOG="${SCRATCH_ROOT}/dvsim.log"
printed_result=0

print_result() {
  local rc="$1"
  echo "HWE_BENCH_RESULTS_START"
  if [[ "$rc" -eq 0 ]]; then
    echo "TEST: ${TEST_NAME} ... PASS"
  else
    echo "TEST: ${TEST_NAME} ... FAIL"
  fi
  echo "HWE_BENCH_RESULTS_END"
  printed_result=1
}

on_exit() {
  local rc=$?
  trap - EXIT
  if [[ "$printed_result" -eq 0 ]]; then
    print_result "$rc"
  fi
  exit "$rc"
}

trap on_exit EXIT

set -e
cd /home/opentitan

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # shellcheck disable=SC1091
  source /etc/opentitan_tools_path.sh
fi

mkdir -p "${SCRATCH_ROOT}"

python - <<'PY'
from pathlib import Path


def replace_once(text: str, needle: str, replacement: str, tag: str) -> str:
    if replacement in text:
        return text
    if needle not in text:
        raise RuntimeError(f"Failed to locate insertion point for {tag}")
    return text.replace(needle, replacement, 1)


vseq_path = Path("/home/opentitan/hw/ip/pwrmgr/dv/env/seq_lib/pwrmgr_main_pd_glitch_alert_vseq.sv")
vseq_path.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0
// Description:
// This sequence injects a main power glitch and checks the fault_status CSR.
class pwrmgr_main_pd_glitch_alert_vseq extends pwrmgr_base_vseq;
  `uvm_object_utils(pwrmgr_main_pd_glitch_alert_vseq)

  `uvm_object_new

  virtual task body();
    uvm_reg_data_t fault_status;

    wait_for_fast_fsm_active();

    cfg.exp_alert_q.push_back(1);

    fork
      cfg.pwrmgr_vif.glitch_power_reset();
      begin
        cfg.pwrmgr_vif.update_ast_main_pok(0);
        cfg.slow_clk_rst_vif.wait_clks(2);
        cfg.pwrmgr_vif.update_ast_main_pok(1);
      end
    join

    cfg.clk_rst_vif.wait_clks(cycles_before_reset);
    `DV_SPINWAIT(wait(cfg.pwrmgr_vif.fast_state == pwrmgr_pkg::FastPwrStateResetPrep &&
                      cfg.pwrmgr_vif.pwr_rst_req.rstreqs[2] == 1);,
                 $sformatf("checker timeout : fast_state %s, pwr_rst_req 0x%x",
                           cfg.pwrmgr_vif.fast_state.name,
                           cfg.pwrmgr_vif.pwr_rst_req.rstreqs),
                 10000)

    csr_rd(.ptr(ral.fault_status), .value(fault_status), .backdoor(1'b1));
    `DV_CHECK_EQ(fault_status[2], 1'b1,
                 $sformatf("fault_status[2] mismatch after main_pd glitch: 0x%0h",
                           fault_status))

    dut_init();
  endtask : body
endclass
""",
    encoding="utf-8",
)

core_path = Path("/home/opentitan/hw/ip/pwrmgr/dv/env/pwrmgr_env.core")
core_text = core_path.read_text(encoding="utf-8")
core_text = replace_once(
    core_text,
    '      - seq_lib/pwrmgr_glitch_vseq.sv: {is_include_file: true}\n',
    '      - seq_lib/pwrmgr_glitch_vseq.sv: {is_include_file: true}\n'
    '      - seq_lib/pwrmgr_main_pd_glitch_alert_vseq.sv: {is_include_file: true}\n',
    "pwrmgr_env.core",
)
core_path.write_text(core_text, encoding="utf-8")

list_path = Path("/home/opentitan/hw/ip/pwrmgr/dv/env/seq_lib/pwrmgr_vseq_list.sv")
list_text = list_path.read_text(encoding="utf-8")
list_text = replace_once(
    list_text,
    '`include "pwrmgr_glitch_vseq.sv"\n',
    '`include "pwrmgr_glitch_vseq.sv"\n'
    '`include "pwrmgr_main_pd_glitch_alert_vseq.sv"\n',
    "pwrmgr_vseq_list.sv",
)
list_path.write_text(list_text, encoding="utf-8")

cfg_path = Path("/home/opentitan/hw/ip/pwrmgr/dv/pwrmgr_sim_cfg.hjson")
cfg_text = cfg_path.read_text(encoding="utf-8")
cfg_text = replace_once(
    cfg_text,
    """    {
      name: pwrmgr_glitch
      uvm_test_seq: pwrmgr_glitch_vseq
      run_opts: ["+test_timeout_ns=1000000"]
    }
""",
    """    {
      name: pwrmgr_glitch
      uvm_test_seq: pwrmgr_glitch_vseq
      run_opts: ["+test_timeout_ns=1000000"]
    }
    {
      name: pwrmgr_main_pd_glitch_alert
      uvm_test_seq: pwrmgr_main_pd_glitch_alert_vseq
      run_opts: ["+test_timeout_ns=1000000"]
    }
""",
    "pwrmgr_sim_cfg.hjson",
)
cfg_path.write_text(cfg_text, encoding="utf-8")
PY

set +e
timeout 1800s ./util/dvsim/dvsim.py hw/ip/pwrmgr/dv/pwrmgr_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --local \
  --max-parallel 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --purge \
  --fixed-seed 1 \
  --build-seed 1 \
  --reseed 1 2>&1 | tee "${DV_LOG}"
rc=${PIPESTATUS[0]}
set -e

print_result "${rc}"
exit "${rc}"
