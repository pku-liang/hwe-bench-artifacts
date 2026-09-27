#!/bin/bash
cd /home/opentitan || exit 1
set -u
set -o pipefail

TEST_NAME="edn_disable_repro"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SCRATCH_ROOT="${TB_ROOT}/scratch"
DVSIM_LOG="${TB_ROOT}/dvsim.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

pass() {
  emit_result "PASS"
  exit 0
}

fail() {
  emit_result "FAIL"
  exit 1
}

show_failure_context() {
  local run_log="$1"
  local build_log="$2"

  if [[ -n "${run_log}" && -f "${run_log}" ]]; then
    tail -n 80 "${run_log}"
    return
  fi

  if [[ -n "${build_log}" && -f "${build_log}" ]]; then
    tail -n 80 "${build_log}"
    return
  fi

  if [[ -f "${DVSIM_LOG}" ]]; then
    tail -n 80 "${DVSIM_LOG}"
  fi
}

inject_repro_vseq() {
  python - <<'PY'
from pathlib import Path

path = Path("/home/opentitan/hw/ip/edn/dv/env/seq_lib/edn_vseq_list.sv")
text = path.read_text(encoding="utf-8")
marker = "class edn_disable_repro_vseq extends edn_base_vseq;"

if marker not in text:
    text = text.replace('`include "edn_common_vseq.sv"\n', '''`include "edn_common_vseq.sv"

class edn_disable_repro_vseq extends edn_base_vseq;
  `uvm_object_utils(edn_disable_repro_vseq)
  `uvm_object_new

  localparam string BootReqPath = "tb.dut.u_edn_core.boot_req_q";

  virtual task body();
    uvm_hdl_data_t boot_req_q;

    super.body();

    `uvm_info(`gfn, "Enable EDN in boot request mode.", UVM_LOW)
    csr_wr(.ptr(ral.ctrl), .value(32'h9));

    `DV_SPINWAIT(
      forever begin
        cfg.clk_rst_vif.wait_clks(1);
        `DV_CHECK_FATAL(uvm_hdl_read(BootReqPath, boot_req_q))
        if (boot_req_q[3:1] != 3'b000) break;
      end
    )

    `uvm_info(`gfn, $sformatf("Observed boot_req_q=0x%0h, disabling EDN.", boot_req_q[3:0]),
              UVM_LOW)
    csr_wr(.ptr(ral.ctrl), .value(32'h0), .backdoor(1));
    cfg.clk_rst_vif.wait_clks(1);

    `DV_CHECK_FATAL(uvm_hdl_read(BootReqPath, boot_req_q))
    `DV_CHECK_EQ_FATAL(boot_req_q[3:0], 4'h0,
                       $sformatf("boot_req_q should clear when EDN is disabled, got 0x%0h",
                                 boot_req_q[3:0]))

    cfg.clk_rst_vif.wait_clks(2);
  endtask
endclass : edn_disable_repro_vseq
''')

text = text.replace('`include "edn_disable_repro_vseq.sv"\n', "")
path.write_text(text, encoding="utf-8")
PY
}

export PATH="/tools/riscv/bin:/tools/verible/bin:${PATH}"
mkdir -p "${TB_ROOT}"
rm -rf "${SCRATCH_ROOT}"

inject_repro_vseq || fail

timeout 1800 python util/dvsim/dvsim.py hw/ip/edn/dv/edn_sim_cfg.hjson \
  -i edn_smoke \
  -t vcs \
  --fixed-seed 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  -ro +UVM_TEST_SEQ=edn_disable_repro_vseq +test_timeout_ns=100000 \
  >"${DVSIM_LOG}" 2>&1
dvsim_rc=$?

run_log="$(find "${SCRATCH_ROOT}" -path '*/run.log' | sort | head -n1)"
build_log="$(find "${SCRATCH_ROOT}" -path '*/build.log' | sort | head -n1)"

if [[ ${dvsim_rc} -eq 124 ]]; then
  echo "[ERROR] Simulation timed out after 1800 seconds."
  show_failure_context "${run_log}" "${build_log}"
  fail
fi

if [[ -n "${run_log}" && -f "${run_log}" ]]; then
  # Prefer the simulator's per-test verdict over dvsim's aggregate exit status.
  if grep -q "TEST PASSED CHECKS" "${run_log}"; then
    pass
  fi

  if grep -q "TEST FAILED CHECKS" "${run_log}"; then
    show_failure_context "${run_log}" "${build_log}"
    fail
  fi
fi

if [[ ${dvsim_rc} -eq 0 ]]; then
  pass
fi

show_failure_context "${run_log}" "${build_log}"
fail
