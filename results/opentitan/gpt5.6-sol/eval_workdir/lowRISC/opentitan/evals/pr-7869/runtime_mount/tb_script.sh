#!/bin/bash
cd /home/opentitan
set -euo pipefail

TEST_NAME="keymgr_storage_err_block"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SEQ_FILE="/home/opentitan/.tb_${TEST_NAME}_vseq.sv"
SEQ_LIST="hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv"
BUILD_LOG="${TB_ROOT}/build.log"
RUN_LOG="${TB_ROOT}/run.log"
ENV_VARS="${TB_ROOT}/HEAD/keymgr-sim-vcs/cover_reg_top/env_vars"
SIMV="${TB_ROOT}/HEAD/keymgr-sim-vcs/cover_reg_top/simv"
RUN_DIR="${TB_ROOT}/HEAD/keymgr-sim-vcs/manual/out"

SECONDS=0
mkdir -p "${TB_ROOT}"

report_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

cat > "${SEQ_FILE}" <<'SV'
class keymgr_storage_err_block_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_storage_err_block_vseq)
  `uvm_object_new

  virtual task body();
    dv_base_reg csr;
    uvm_reg_data_t committed_val;
    uvm_reg_data_t poison_val;
    uvm_reg_data_t write_val;
    uvm_reg_data_t after_val;
    string alert_name;

    do_op_before_init = 1'b0;
    dut_init();

    csr = ral.reseed_interval_shadowed;
    csr_peek(.ptr(csr), .value(committed_val), .kind(BkdrRegPathRtlCommitted));
    poison_val = committed_val ^ 16'h1;
    write_val = committed_val ^ 16'h55aa;
    if (write_val == committed_val || write_val == poison_val) begin
      write_val = committed_val + 16'h2;
    end

    `uvm_info(`gfn, $sformatf("Inject storage error into %0s: old=0x%0h poison=0x%0h new=0x%0h",
                              csr.get_name(), committed_val, poison_val, write_val), UVM_MEDIUM)

    csr_poke(.ptr(csr), .value(poison_val), .kind(BkdrRegPathRtlCommitted), .predict(0));
    cfg.clk_rst_vif.wait_clks(2);

    alert_name = csr.get_storage_err_alert_name();
    `DV_SPINWAIT(while (!cfg.m_alert_agent_cfg[alert_name].vif.get_alert())
                   cfg.clk_rst_vif.wait_clks(1);,
                 $sformatf("%0s storage_err alert not detected", csr.get_name()))
    `DV_SPINWAIT(cfg.m_alert_agent_cfg[alert_name].vif.wait_ack_complete();,
                 $sformatf("timeout for alert:%0s", alert_name))

    csr_wr(.ptr(csr), .value(write_val), .predict(0));
    cfg.clk_rst_vif.wait_clks(2);
    csr_peek(.ptr(csr), .value(after_val), .kind(BkdrRegPathRtlCommitted));

    `DV_CHECK_EQ(after_val, poison_val,
                 $sformatf("%0s updated after storage error: poison=0x%0h after=0x%0h write=0x%0h",
                           csr.get_name(), poison_val, after_val, write_val))

    dut_init();
  endtask
endclass
SV

if ! grep -q 'keymgr_storage_err_block_vseq' "${SEQ_LIST}"; then
  printf '\n`include "%s"\n' "${SEQ_FILE}" >> "${SEQ_LIST}"
fi

set +e
timeout 1800 python util/dvsim/dvsim.py \
  hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i keymgr_shadow_reg_errors \
  -t vcs \
  --build-only \
  --scratch-root "${TB_ROOT}" \
  --purge | tee "${BUILD_LOG}"
build_rc=${PIPESTATUS[0]}
set -e

if [ "${build_rc}" -ne 0 ] || [ ! -f "${SIMV}" ] || [ ! -f "${ENV_VARS}" ]; then
  report_result FAIL
  exit 1
fi

remaining=$((1800 - SECONDS))
if [ "${remaining}" -le 0 ]; then
  report_result FAIL
  exit 1
fi

mkdir -p "${RUN_DIR}"

set +e
timeout "${remaining}" bash -lc "
  set -e
  set -a
  source '${ENV_VARS}'
  set +a
  export dv_root=/home/opentitan/hw/dv
  export proj_root=/home/opentitan
  cd '${RUN_DIR}'
  '${SIMV}' \
    +en_scb=0 \
    +UVM_NO_RELNOTES \
    +UVM_VERBOSITY=UVM_LOW \
    -licqueue \
    -ucli \
    -do /home/opentitan/hw/dv/tools/sim.tcl \
    +ntb_random_seed=1 \
    -assert nopostproc \
    +UVM_TESTNAME=keymgr_base_test \
    +UVM_TEST_SEQ=keymgr_storage_err_block_vseq
" | tee "${RUN_LOG}"
run_rc=${PIPESTATUS[0]}
set -e

if [ "${run_rc}" -eq 0 ] && grep -q "TEST PASSED CHECKS" "${RUN_LOG}"; then
  report_result PASS
  exit 0
fi

report_result FAIL
exit 1
