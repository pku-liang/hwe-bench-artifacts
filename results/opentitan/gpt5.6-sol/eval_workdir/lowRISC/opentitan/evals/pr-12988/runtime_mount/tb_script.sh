#!/bin/bash
set -u -o pipefail

cd /home/opentitan

export VCS_ARCH_OVERRIDE=linux

TB_ROOT=/home/opentitan/.tb_pwrmgr_esc_rst_cdc
mkdir -p "${TB_ROOT}"

python - <<'PY'
from pathlib import Path

path = Path("hw/ip/pwrmgr/dv/env/pwrmgr_if.sv")
text = path.read_text(encoding="utf-8")
needle = "  logic intr_status;\n  always_comb intr_status = `PATH_TO_DUT.reg2hw.intr_state.q;\n\n"
debug_block = (
    "  // Debug hooks for directed CDC reproduction.\n"
    "  logic esc_rst_req_rx;\n"
    "  logic slow_esc_rst_req;\n"
    "  always_comb esc_rst_req_rx = `PATH_TO_DUT.u_esc_rx.esc_req_o;\n"
    "  always_comb slow_esc_rst_req = `PATH_TO_DUT.u_cdc.slow_peri_reqs_o.rstreqs"
    "[pwrmgr_pkg::ResetEscIdx];\n\n"
)

if debug_block not in text:
    if needle not in text:
        raise SystemExit("failed to locate insertion point in pwrmgr_if.sv")
    text = text.replace(needle, needle + debug_block, 1)
    path.write_text(text, encoding="utf-8")
PY

cat > hw/ip/pwrmgr/dv/env/seq_lib/pwrmgr_global_esc_vseq.sv <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0
// Description:
// Directed reproduction of the esc_rst CDC bug.
class pwrmgr_global_esc_vseq extends pwrmgr_base_vseq;
  `uvm_object_utils(pwrmgr_global_esc_vseq)

  `uvm_object_new

  virtual task body();
    wait_for_fast_fsm_active();

    // Place a short escalation pulse entirely between slow clock edges.
    @(cfg.slow_clk_rst_vif.cb);
    @(cfg.clk_rst_vif.cb);
    send_escalation_reset();
    repeat (2) @(cfg.clk_rst_vif.cb);
    clear_escalation_reset();

    `DV_SPINWAIT(wait(cfg.pwrmgr_vif.esc_rst_req_rx == 1'b1);,
                 "Timed out waiting for prim_esc_receiver to detect escalation pulse", 2000)
    `DV_SPINWAIT(wait(cfg.pwrmgr_vif.slow_esc_rst_req == 1'b1);,
                 "Timed out waiting for escalation request to cross into the slow domain", 20000)
    `DV_SPINWAIT(wait(cfg.pwrmgr_vif.pwr_rst_req.rst_lc_req != '0);,
                 "Timed out waiting for rst_lc_req after slow-domain capture", 20000)

    // Mirror the DV update discussed in the PR thread: clear the latched request via rst_esc_ni.
    cfg.esc_clk_rst_vif.apply_reset(.pre_reset_dly_clks(0), .reset_width_clks(5));
    clear_escalation_reset();
    `DV_SPINWAIT(wait(cfg.pwrmgr_vif.pwr_rst_req.rst_lc_req == '0);,
                 "Timed out waiting for rst_lc_req to clear after rst_esc_ni", 20000)
    wait_for_fast_fsm_active();
  endtask

endclass
EOF

set +e
timeout 1800 ./util/dvsim/dvsim.py \
  hw/ip/pwrmgr/dv/pwrmgr_sim_cfg.hjson \
  -i pwrmgr_global_esc \
  -t vcs \
  --fixed-seed 1 \
  --max-parallel 1 \
  --local \
  --scratch-root "${TB_ROOT}" \
  --purge \
  --no-rerun
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: pwrmgr_esc_rst_cdc ... PASS"
else
  echo "TEST: pwrmgr_esc_rst_cdc ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
