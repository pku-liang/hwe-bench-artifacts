#!/bin/bash
set -euo pipefail

cd /home/opentitan
export PATH=/tools/riscv/bin:$PATH

TB_DIR=/home/opentitan/.tb_keymgr_init_lc_disable
SIM_CFG="$TB_DIR/keymgr_init_lc_disable_sim_cfg.hjson"
SCRATCH_ROOT="$TB_DIR/scratch"
TEST_NAME=keymgr_init_lc_disable

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > hw/ip/keymgr/dv/env/seq_lib/keymgr_init_lc_disable_vseq.sv <<'SV'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class keymgr_init_lc_disable_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_init_lc_disable_vseq)
  `uvm_object_new

  keymgr_scoreboard scb_h;

  virtual task pre_start();
    uvm_component comp;

    super.pre_start();
    cfg.en_scb = 0;

    comp = uvm_root::get().find("uvm_test_top.env.scoreboard");
    `DV_CHECK_NE_FATAL(comp, null)
    `downcast(scb_h, comp)
    scb_h.do_alert_check = 0;
  endtask

  virtual task body();
    `uvm_info(`gfn, "Start deterministic LC-disable during init sequence", UVM_MEDIUM)

    cfg.keymgr_vif.keymgr_en = lc_ctrl_pkg::On;
    keymgr_advance(.wait_done(0));

    wait (cfg.keymgr_vif.start_edn_req == 1'b1);
    cfg.clk_rst_vif.wait_clks(1);
    cfg.keymgr_vif.keymgr_en = lc_ctrl_pkg::Off;

    csr_spinwait(.ptr(ral.op_status.status), .exp_data(keymgr_pkg::OpWip),
                 .compare_op(CompareOpNe), .spinwait_delay_ns(10));

    csr_rd_check(.ptr(ral.op_status), .compare_value(keymgr_pkg::OpDoneFail));
    csr_rd_check(.ptr(ral.working_state), .compare_value(keymgr_pkg::StInvalid));
    cfg.clk_rst_vif.wait_clks(5);
  endtask

  virtual function bit get_check_en();
    return 0;
  endfunction

  task post_start();
    if (scb_h != null) begin
      scb_h.do_alert_check = 1;
    end
    cfg.en_scb = 1;
    super.post_start();
  endtask
endclass : keymgr_init_lc_disable_vseq
SV

if ! grep -Fq '`include "keymgr_init_lc_disable_vseq.sv"' \
    hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv; then
  printf '\n`include "keymgr_init_lc_disable_vseq.sv"\n' \
    >> hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv
fi

python - <<'PY'
from pathlib import Path

env_core = Path("/home/opentitan/hw/ip/keymgr/dv/env/keymgr_env.core")
env_core_text = env_core.read_text(encoding="utf-8")
env_core_entry = '      - seq_lib/keymgr_init_lc_disable_vseq.sv: {is_include_file: true}\n'
env_core_marker = '      - seq_lib/keymgr_vseq_list.sv: {is_include_file: true}\n'
if "keymgr_init_lc_disable_vseq.sv" not in env_core_text:
    env_core_text = env_core_text.replace(env_core_marker, env_core_entry + env_core_marker, 1)
    env_core.write_text(env_core_text, encoding="utf-8")

src = Path("/home/opentitan/hw/ip/keymgr/dv/keymgr_sim_cfg.hjson").read_text(encoding="utf-8")
entry = """
    {
      name: keymgr_init_lc_disable
      uvm_test_seq: keymgr_init_lc_disable_vseq
    }
"""
marker = "\n  ]\n\n  // List of regressions.\n"
if "name: keymgr_init_lc_disable" not in src:
    src = src.replace(marker, entry + marker, 1)
Path("/home/opentitan/.tb_keymgr_init_lc_disable/keymgr_init_lc_disable_sim_cfg.hjson").write_text(
    src, encoding="utf-8"
)
PY

set +e
timeout 1800 ./util/dvsim/dvsim.py "$SIM_CFG" \
  -i "$TEST_NAME" \
  -t vcs \
  --local \
  --max-parallel 1 \
  --fixed-seed 9 \
  --scratch-root "$SCRATCH_ROOT" \
  --branch tbgen-keymgr-init-lc-disable \
  --print-interval 30 \
  --verbose
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
