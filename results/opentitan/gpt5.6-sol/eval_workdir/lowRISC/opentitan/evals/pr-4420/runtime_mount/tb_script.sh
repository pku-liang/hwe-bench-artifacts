#!/bin/bash
cd /home/opentitan || exit 1

set -u
set -o pipefail

TEST_NAME="keymgr_init_after_done"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SCRATCH_DIR="${TB_ROOT}/keymgr.sim.vcs/${TEST_NAME}"
DVSIM_LOG="${TB_ROOT}/dvsim_stdout.log"
BUILD_LOG="${SCRATCH_DIR}/default/build.log"
RUN_LOG="${SCRATCH_DIR}/0.${TEST_NAME}/out/run.log"
VSEQ_FILE="/home/opentitan/hw/ip/keymgr/dv/env/seq_lib/${TEST_NAME}_vseq.sv"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_ROOT}"
mkdir -p "${TB_ROOT}"

if ! grep -q "${TEST_NAME}_vseq" hw/ip/keymgr/dv/env/keymgr_env.core; then
  perl -0pi -e 's#- seq_lib/keymgr_op_at_wipe_state_vseq\.sv: \{is_include_file: true\}#- seq_lib/keymgr_init_after_done_vseq.sv: {is_include_file: true}#' \
    hw/ip/keymgr/dv/env/keymgr_env.core
fi

if ! grep -q "${TEST_NAME}_vseq" hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv; then
  perl -0pi -e 's#`include "keymgr_op_at_wipe_state_vseq\.sv"#`include "keymgr_init_after_done_vseq.sv"#' \
    hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv
fi

if ! grep -q "name: ${TEST_NAME}" hw/ip/keymgr/dv/keymgr_sim_cfg.hjson; then
  perl -0pi -e 's#\{\n\s+name: keymgr_op_at_wipe_state\n\s+uvm_test_seq: keymgr_op_at_wipe_state_vseq\n\s+// StWipe only lasts for several cycles, don.t add delay during CSR access\n\s+run_opts: \["\+zero_delays=1"\]\n\s+\}#\{\n      name: keymgr_init_after_done\n      uvm_test_seq: keymgr_init_after_done_vseq\n    \}#' \
    hw/ip/keymgr/dv/keymgr_sim_cfg.hjson
fi

cat > "${VSEQ_FILE}" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class keymgr_init_after_done_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_init_after_done_vseq)
  `uvm_object_new

  constraint do_op_before_init_c {
    do_op_before_init == 0;
  }

  virtual task body();
    bit [TL_DW-1:0] cfgen_val;

    csr_rd_check(.ptr(ral.cfgen), .compare_value(1));
    csr_wr(.csr(ral.key_version), .value(32'h1));
    csr_rd_check(.ptr(ral.key_version), .compare_value(32'h1));

    `uvm_info(`gfn, "Writing init after initialization is complete", UVM_MEDIUM)
    ral.control.init.set(1'b1);
    csr_update(.csr(ral.control));
    ral.control.init.set(1'b0);

    cfg.clk_rst_vif.wait_clks(5);
    csr_rd(.ptr(ral.cfgen), .value(cfgen_val));
    `DV_CHECK_EQ(cfgen_val[0], 1'b1)

    csr_wr(.csr(ral.key_version), .value(32'h2));
    csr_rd_check(.ptr(ral.key_version), .compare_value(32'h2));
  endtask : body
endclass : keymgr_init_after_done_vseq
EOF

timeout 1700s python util/dvsim/dvsim.py \
  hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed 3178879435 \
  --scratch-root "${TB_ROOT}" \
  --branch "${TEST_NAME}" \
  --max-parallel 1 \
  --no-rerun \
  --purge \
  --print-interval 30 2>&1 | tee "${DVSIM_LOG}"
dvsim_rc=${PIPESTATUS[0]}

if [[ -f "${RUN_LOG}" ]] && grep -q "TEST PASSED CHECKS" "${RUN_LOG}"; then
  emit_result "PASS"
  exit 0
fi

if [[ "${dvsim_rc}" -eq 124 ]]; then
  emit_result "FAIL"
  exit 124
fi

emit_result "FAIL"
exit 1
