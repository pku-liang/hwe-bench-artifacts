#!/bin/bash
cd /home/opentitan || exit 1
set -uo pipefail

TEST_NAME="edn_cmd_rdy_status"
SIM_CFG="/home/opentitan/hw/ip/edn/dv/edn_sim_cfg.hjson"
SEQ_FILE="/home/opentitan/hw/ip/edn/dv/env/seq_lib/edn_smoke_vseq.sv"
SCRATCH_ROOT="/home/opentitan/.tb_edn_cmd_rdy"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

emit_fail() {
  emit_result "FAIL"
  exit 1
}

python - <<'PY' || emit_fail
from pathlib import Path

sim_cfg = Path("/home/opentitan/hw/ip/edn/dv/edn_sim_cfg.hjson")
text = sim_cfg.read_text(encoding="utf-8")
if "name: edn_cmd_rdy_status" not in text:
    needle = "    {\n      name: edn_genbits\n"
    insert = """    {
      name: edn_cmd_rdy_status
      uvm_test: edn_smoke_test
      uvm_test_seq: edn_cmd_rdy_status_vseq
      reseed: 1
      run_opts: ["+en_scb=0"]
    }

"""
    if needle not in text:
        raise SystemExit("Failed to locate edn_genbits entry in edn_sim_cfg.hjson")
    text = text.replace(needle, insert + needle, 1)
    sim_cfg.write_text(text, encoding="utf-8")

seq = Path("/home/opentitan/hw/ip/edn/dv/env/seq_lib/edn_smoke_vseq.sv")
seq_text = seq.read_text(encoding="utf-8")
if "class edn_cmd_rdy_status_vseq" not in seq_text:
    seq_text += """

class edn_cmd_rdy_status_vseq extends edn_base_vseq;
  `uvm_object_utils(edn_cmd_rdy_status_vseq)

  `uvm_object_new

  task body();
    csr_spinwait(.ptr(ral.sw_cmd_sts.cmd_rdy), .exp_data(1'b1));

    csr_wr(.ptr(ral.sw_cmd_req), .value(32'h1));
    csr_rd_check(.ptr(ral.sw_cmd_sts.cmd_rdy), .compare_value(1'b0));

    csr_spinwait(.ptr(ral.intr_state.edn_cmd_req_done), .exp_data(1'b1));
    check_interrupts(.interrupts((1 << CmdReqDone)), .check_set(1'b1));
    csr_spinwait(.ptr(ral.sw_cmd_sts.cmd_rdy), .exp_data(1'b1));
  endtask

endclass
"""
    seq.write_text(seq_text, encoding="utf-8")
PY

set +e
./util/dvsim/dvsim.py "${SIM_CFG}" \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --reseed 1 \
  --max-parallel 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --purge
rc=$?
set -e

if [[ ${rc} -eq 0 ]]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit ${rc}
