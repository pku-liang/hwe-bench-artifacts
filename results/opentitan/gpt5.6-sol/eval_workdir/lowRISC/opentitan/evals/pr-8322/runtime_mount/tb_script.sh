#!/bin/bash
set -uo pipefail

cd /home/opentitan

TEST_NAME="keymgr_sideload_regwen"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SEQ_FILE="hw/ip/keymgr/dv/env/seq_lib/${TEST_NAME}_vseq.sv"
VSEQ_LIST="hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv"
ENV_CORE="hw/ip/keymgr/dv/env/keymgr_env.core"
SIM_CFG="hw/ip/keymgr/dv/keymgr_sim_cfg.hjson"
RUN_LOG="${TB_ROOT}/dvsim_stdout.log"
SCRATCH_ROOT="${TB_ROOT}/scratch"

mkdir -p "${TB_ROOT}"

cat > "${SEQ_FILE}" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class keymgr_sideload_regwen_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_sideload_regwen_vseq)
  `uvm_object_new

  bit write_attempted;
  localparam bit [TL_DW-1:0] SideloadClrVal = 32'h1;

  virtual task body();
    bit [TL_DW-1:0] op_status_val;
    bit [TL_DW-1:0] rd_val;

    fork
      begin
        forever begin
          csr_rd(ral.op_status, op_status_val, .backdoor(1));
          if (op_status_val == keymgr_pkg::OpWip) begin
            wait_no_outstanding_access();
            csr_rd(ral.op_status, op_status_val, .backdoor(1));
            if (op_status_val == keymgr_pkg::OpWip) begin
              `uvm_info(`gfn, "Write sideload_clear while cfg_regwen is low", UVM_MEDIUM)
              csr_wr(.ptr(ral.sideload_clear), .value(SideloadClrVal));
              write_attempted = 1'b1;
              break;
            end
          end
          cfg.clk_rst_vif.wait_clks(1);
        end
      end
      begin
        keymgr_advance(.wait_done(1));
      end
    join

    `DV_CHECK_EQ(write_attempted, 1'b1)
    csr_rd(.ptr(ral.sideload_clear), .value(rd_val));
    `DV_CHECK_EQ(rd_val[2:0], 3'h0,
                 $sformatf("sideload_clear must stay zero when cfg_regwen is low, got 0x%0h",
                           rd_val[2:0]))
  endtask
endclass
EOF

python - <<'PY'
from pathlib import Path

vseq = Path("hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv")
inc = '`include "keymgr_sideload_regwen_vseq.sv"\n'
text = vseq.read_text(encoding="utf-8")
if inc not in text:
    anchor = '`include "keymgr_cfg_regwen_vseq.sv"\n'
    if anchor not in text:
        raise SystemExit("missing anchor in keymgr_vseq_list.sv")
    text = text.replace(anchor, anchor + inc)
    vseq.write_text(text, encoding="utf-8")

cfg = Path("hw/ip/keymgr/dv/keymgr_sim_cfg.hjson")
text = cfg.read_text(encoding="utf-8")
if "name: keymgr_sideload_regwen" not in text:
    anchor = """    {
      name: keymgr_cfg_regwen
      uvm_test_seq: keymgr_cfg_regwen_vseq
      // This test is to check reg programming is gated when cfg_regwen=0, it's timing sensitive
      run_opts: ["+zero_delays=1"]
    }

"""
    block = anchor + """    {
      name: keymgr_sideload_regwen
      uvm_test_seq: keymgr_sideload_regwen_vseq
    }

"""
    if anchor not in text:
        raise SystemExit("missing anchor in keymgr_sim_cfg.hjson")
    text = text.replace(anchor, block)
    cfg.write_text(text, encoding="utf-8")

core = Path("hw/ip/keymgr/dv/env/keymgr_env.core")
text = core.read_text(encoding="utf-8")
entry = "      - seq_lib/keymgr_sideload_regwen_vseq.sv: {is_include_file: true}\n"
if entry not in text:
    anchor = "      - seq_lib/keymgr_cfg_regwen_vseq.sv: {is_include_file: true}\n"
    if anchor not in text:
        raise SystemExit("missing anchor in keymgr_env.core")
    text = text.replace(anchor, anchor + entry)
    core.write_text(text, encoding="utf-8")
PY

set +e
./util/dvsim/dvsim.py "${SIM_CFG}" \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --local \
  --max-parallel 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --branch "${TEST_NAME}" \
  --purge \
  --no-rerun \
  2>&1 | tee "${RUN_LOG}"
rc=${PIPESTATUS[0]}
set -e

BUILD_LOG="$(find "${SCRATCH_ROOT}" -type f -name build.log | head -n 1)"
SIM_LOG="$(find "${SCRATCH_ROOT}" -type f -name run.log | head -n 1)"

if [[ -n "${BUILD_LOG}" && -f "${BUILD_LOG}" ]]; then
  echo "[TB] build.log: ${BUILD_LOG}"
  tail -n 80 "${BUILD_LOG}"
fi

if [[ -n "${SIM_LOG}" && -f "${SIM_LOG}" ]]; then
  echo "[TB] run.log: ${SIM_LOG}"
  tail -n 120 "${SIM_LOG}"
fi

echo "HWE_BENCH_RESULTS_START"
if [[ ${rc} -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit ${rc}
