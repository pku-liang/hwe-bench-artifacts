#!/bin/bash
set -euo pipefail
cd /home/opentitan

TEST_NAME="keymgr_init_lc_disable"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SCRATCH_ROOT="${TB_ROOT}/scratch"
SEQ_FILE="hw/ip/keymgr/dv/env/seq_lib/${TEST_NAME}_vseq.sv"
CORE_FILE="hw/ip/keymgr/dv/env/keymgr_env.core"
VSEQ_LIST_FILE="hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv"
SIM_CFG_FILE="hw/ip/keymgr/dv/keymgr_sim_cfg.hjson"
IF_FILE="hw/ip/keymgr/dv/env/keymgr_if.sv"
RUN_LOG="${TB_ROOT}/dvsim.log"

report_result() {
  local rc=$?
  trap - EXIT
  echo "HWE_BENCH_RESULTS_START"
  if [[ ${rc} -eq 0 ]]; then
    echo "TEST: ${TEST_NAME} ... PASS"
  else
    echo "TEST: ${TEST_NAME} ... FAIL"
  fi
  echo "HWE_BENCH_RESULTS_END"
  exit "${rc}"
}

trap report_result EXIT

rm -rf "${TB_ROOT}"
mkdir -p "${TB_ROOT}"

cat > "${SEQ_FILE}" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class keymgr_init_lc_disable_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_init_lc_disable_vseq)
  `uvm_object_new

  constraint do_op_before_init_c {
    do_op_before_init == 0;
  }

  virtual task body();
    bit [TL_DW-1:0] op_status;
    bit [TL_DW-1:0] err_code;

    `uvm_info(`gfn, "Trigger lc disable during reset advance", UVM_MEDIUM)

    ral.control.start.set(1'b1);
    ral.control.operation.set(keymgr_pkg::OpAdvance);
    csr_update(.csr(ral.control));
    ral.control.start.set(1'b0);

    // Drop lc enable while the controller is still in the randomization phase so that the
    // synchronized disable reaches StCtrlRootKey / init deterministically.
    cfg.keymgr_vif.wait_for_init_disable_window();
    cfg.keymgr_vif.keymgr_en = lc_ctrl_pkg::Off;

    csr_spinwait(.ptr(ral.op_status.status),
                 .exp_data(keymgr_pkg::OpWip),
                 .compare_op(CompareOpNe),
                 .spinwait_delay_ns(100));

    csr_rd(.ptr(ral.op_status), .value(op_status));
    `DV_CHECK_EQ(op_status[2:0], keymgr_pkg::OpDoneFail)

    csr_rd(.ptr(ral.err_code), .value(err_code));
    `DV_CHECK_EQ(err_code[keymgr_pkg::ErrInvalidOp], 1'b1)
  endtask : body

endclass : keymgr_init_lc_disable_vseq
EOF

python <<'PY'
from pathlib import Path

core_path = Path("hw/ip/keymgr/dv/env/keymgr_env.core")
core_text = core_path.read_text(encoding="utf-8")
core_anchor = "      - seq_lib/keymgr_stress_all_vseq.sv: {is_include_file: true}\n"
core_line = "      - seq_lib/keymgr_init_lc_disable_vseq.sv: {is_include_file: true}\n"
if "seq_lib/keymgr_init_lc_disable_vseq.sv" not in core_text:
    if core_anchor not in core_text:
        raise SystemExit("Failed to patch keymgr_env.core for directed vseq")
    core_text = core_text.replace(core_anchor, core_anchor + core_line, 1)
    core_path.write_text(core_text, encoding="utf-8")

vseq_list_path = Path("hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv")
vseq_list_text = vseq_list_path.read_text(encoding="utf-8")
include_line = '`include "keymgr_init_lc_disable_vseq.sv"\n'
if include_line not in vseq_list_text:
    vseq_list_path.write_text(vseq_list_text + include_line, encoding="utf-8")

if_path = Path("hw/ip/keymgr/dv/env/keymgr_if.sv")
if_text = if_path.read_text(encoding="utf-8")
if_anchor = """  function automatic bit get_keymgr_en();
    return keymgr_en_sync2 === lc_ctrl_pkg::On;
  endfunction
"""
if_task = """  task automatic wait_for_init_disable_window();
    wait (tb.dut.u_ctrl.state_q == tb.dut.u_ctrl.StCtrlRandom);
    @(posedge clk);
  endtask

  function automatic bit get_keymgr_en();
    return keymgr_en_sync2 === lc_ctrl_pkg::On;
  endfunction
"""
if "task automatic wait_for_init_disable_window();" not in if_text:
    if if_anchor not in if_text:
        raise SystemExit("Failed to patch keymgr_if.sv with init window helper")
    if_text = if_text.replace(if_anchor, if_task, 1)
    if_path.write_text(if_text, encoding="utf-8")

sim_cfg_path = Path("hw/ip/keymgr/dv/keymgr_sim_cfg.hjson")
sim_cfg_text = sim_cfg_path.read_text(encoding="utf-8")
sim_anchor = """    {
      name: keymgr_stress_all
      uvm_test_seq: keymgr_stress_all_vseq
    }
  ]
"""
sim_block = """    {
      name: keymgr_stress_all
      uvm_test_seq: keymgr_stress_all_vseq
    }

    {
      name: keymgr_init_lc_disable
      uvm_test_seq: keymgr_init_lc_disable_vseq
    }
  ]
"""
if "name: keymgr_init_lc_disable" not in sim_cfg_text:
    if sim_anchor not in sim_cfg_text:
        raise SystemExit("Failed to patch keymgr_sim_cfg.hjson for directed test")
    sim_cfg_text = sim_cfg_text.replace(sim_anchor, sim_block, 1)
    sim_cfg_path.write_text(sim_cfg_text, encoding="utf-8")
PY

set +e
./util/dvsim/dvsim.py hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --local \
  --max-parallel 1 \
  --fixed-seed 1 \
  --reseed 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --proj-root /home/opentitan \
  --branch "${TEST_NAME}" \
  --no-rerun \
  2>&1 | tee "${RUN_LOG}"
rc=${PIPESTATUS[0]}
set -e

exit ${rc}
