#!/bin/bash

set -uo pipefail

TEST_NAME="otp_ctrl_dai_digest_read"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
SCRATCH_ROOT="/home/opentitan/util/dvsim/scratch/HEAD/otp_ctrl-sim-vcs"
DVSIM_LOG="${TB_DIR}/dvsim.log"
BUILD_LOG="${SCRATCH_ROOT}/default/build.log"
RUN_LOG="${SCRATCH_ROOT}/0.${TEST_NAME}/out/run.log"
RESULT_LOG=""
TEST_STATUS="FAIL"

emit_result() {
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${TEST_STATUS}"
  echo "HWE_BENCH_RESULTS_END"
}

trap emit_result EXIT

cd /home/opentitan || exit 1

mkdir -p "${TB_DIR}"

python - <<'PY'
from pathlib import Path

seq_path = Path("/home/opentitan/hw/ip/otp_ctrl/dv/env/seq_lib/otp_ctrl_dai_digest_read_vseq.sv")
seq_path.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class otp_ctrl_dai_digest_read_vseq extends otp_ctrl_base_vseq;
  `uvm_object_utils(otp_ctrl_dai_digest_read_vseq)

  `uvm_object_new

  virtual task dai_rd_exact(bit [TL_AW-1:0] addr,
                            output bit [TL_DW-1:0] rdata0,
                            output bit [TL_DW-1:0] rdata1,
                            output bit [TL_DW-1:0] status);
    csr_wr(ral.direct_access_address, addr);
    csr_wr(ral.direct_access_cmd, int'(otp_ctrl_pkg::DaiRead));
    csr_spinwait(ral.intr_state.otp_operation_done, 1);
    csr_rd(ral.status, status);
    csr_rd(ral.direct_access_rdata_0, rdata0);
    if (is_secret(addr)) begin
      csr_rd(ral.direct_access_rdata_1, rdata1);
    end
    csr_wr(ral.intr_state, 1'b1 << OtpOperationDone);
  endtask

  task body();
    bit [TL_DW-1:0] status;
    bit [TL_DW-1:0] rdata0;
    bit [TL_DW-1:0] rdata1;
    bit [TL_DW-1:0] digest0;
    bit [TL_DW-1:0] digest1;

    do_otp_ctrl_init = 1'b1;
    dut_init();
    do_otp_ctrl_init = 1'b0;
    cfg.clk_rst_vif.wait_clks(2);
    csr_rd_check(.ptr(ral.status), .compare_value(OtpDaiIdle));

    `uvm_info(`gfn, "Read secret digest through DAI before programming digest", UVM_MEDIUM)
    dai_rd_exact(Secret2DigestOffset, rdata0, rdata1, status);
    `DV_CHECK_EQ_FATAL(status, OtpDaiIdle)
    `DV_CHECK_EQ_FATAL(rdata0, '0)
    `DV_CHECK_EQ_FATAL(rdata1, '0)

    `uvm_info(`gfn, "Program secret digest and verify DAI read still works after lock", UVM_MEDIUM)
    cal_digest(Secret2Idx);
    dut_init();
    cfg.clk_rst_vif.wait_clks(2);

    csr_rd(.ptr(ral.secret2_digest_0), .value(digest0));
    csr_rd(.ptr(ral.secret2_digest_1), .value(digest1));
    dai_rd_exact(Secret2DigestOffset, rdata0, rdata1, status);
    `DV_CHECK_EQ_FATAL(status, OtpDaiIdle)
    `DV_CHECK_EQ_FATAL(rdata0, digest0)
    `DV_CHECK_EQ_FATAL(rdata1, digest1)
  endtask
endclass
""",
    encoding="utf-8",
)

vseq_list = Path("/home/opentitan/hw/ip/otp_ctrl/dv/env/seq_lib/otp_ctrl_vseq_list.sv")
include_line = '`include "otp_ctrl_dai_digest_read_vseq.sv"\n'
text = vseq_list.read_text(encoding="utf-8")
if include_line not in text:
    vseq_list.write_text(text + include_line, encoding="utf-8")

env_core = Path("/home/opentitan/hw/ip/otp_ctrl/dv/env/otp_ctrl_env.core")
core_line = "      - seq_lib/otp_ctrl_dai_digest_read_vseq.sv: {is_include_file: true}\n"
text = env_core.read_text(encoding="utf-8")
anchor = "      - seq_lib/otp_ctrl_macro_errs_vseq.sv: {is_include_file: true}\n"
if core_line not in text:
    env_core.write_text(text.replace(anchor, anchor + core_line), encoding="utf-8")

sim_cfg = Path("/home/opentitan/hw/ip/otp_ctrl/dv/otp_ctrl_sim_cfg.hjson")
test_entry = """

    {
      name: otp_ctrl_dai_digest_read
      uvm_test_seq: otp_ctrl_dai_digest_read_vseq
      run_opts: ["+en_scb=0"]
      reseed: 1
    }
"""
text = sim_cfg.read_text(encoding="utf-8")
anchor = """    {
      name: otp_ctrl_macro_errs
      uvm_test_seq: otp_ctrl_macro_errs_vseq
    }
"""
if "name: otp_ctrl_dai_digest_read" not in text:
    sim_cfg.write_text(text.replace(anchor, anchor + test_entry), encoding="utf-8")
PY

cd /home/opentitan/util/dvsim || exit 1
source /etc/opentitan_tools_path.sh || true
rm -rf "${SCRATCH_ROOT}"

timeout 1800 python dvsim.py /home/opentitan/hw/ip/otp_ctrl/dv/otp_ctrl_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  --tool vcs \
  --fixed-seed 1 \
  >"${DVSIM_LOG}" 2>&1
dvsim_rc=$?

if [[ -f "${RUN_LOG}" ]]; then
  RESULT_LOG="${RUN_LOG}"
elif [[ -f "${DVSIM_LOG}" ]]; then
  RESULT_LOG="${DVSIM_LOG}"
fi

if [[ -f "${RUN_LOG}" ]] && \
   grep -q "TEST PASSED CHECKS" "${RUN_LOG}" && \
   grep -Eq "UVM_ERROR : *0" "${RUN_LOG}" && \
   grep -Eq "UVM_FATAL : *0" "${RUN_LOG}"; then
  tail -n 80 "${RESULT_LOG}"
  TEST_STATUS="PASS"
  exit 0
fi

if [[ -n "${RESULT_LOG}" ]]; then
  tail -n 80 "${RESULT_LOG}"
elif [[ -f "${BUILD_LOG}" ]]; then
  tail -n 80 "${BUILD_LOG}"
else
  tail -n 80 "${DVSIM_LOG}" 2>/dev/null || true
fi

if [[ ${dvsim_rc} -eq 124 ]]; then
  exit 124
fi
exit 1
