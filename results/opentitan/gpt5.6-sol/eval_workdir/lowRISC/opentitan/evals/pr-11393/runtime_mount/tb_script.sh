#!/bin/bash
set -euo pipefail

cd /home/opentitan

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Toolchain and Verible are installed during prepare stage.
  source /etc/opentitan_tools_path.sh
fi

TEST_NAME="keymgr_recov_alert_index"
VSEQ_DIR="/home/opentitan/hw/ip/keymgr/dv/env/seq_lib"
VSEQ_FILE="${VSEQ_DIR}/${TEST_NAME}_vseq.sv"
VSEQ_LIST="/home/opentitan/hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv"
ENV_CORE="/home/opentitan/hw/ip/keymgr/dv/env/keymgr_env.core"
SIM_CFG="/home/opentitan/hw/ip/keymgr/dv/keymgr_sim_cfg.hjson"

cat > "${VSEQ_FILE}" <<'EOF'
class keymgr_recov_alert_index_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_recov_alert_index_vseq)
  `uvm_object_new

  virtual task pre_start();
    do_keymgr_init = 1'b0;
    super.pre_start();
    en_auto_alerts_response = 0;
    cfg.en_scb = 0;
  endtask

  task body();
    bit [TL_DW-1:0] alert_req;
    bit idx0_seen = 1'b0;
    bit idx1_seen = 1'b0;
    dv_base_reg alert_test_csr;
    uvm_reg_field recov_field;
    string idx0_name;
    string idx1_name;

    alert_test_csr = ral.get_dv_base_reg_by_name("alert_test");
    recov_field = ral.get_field_by_name("recov_operation_err");
    idx0_name = cfg.list_of_alerts[0];
    idx1_name = cfg.list_of_alerts[1];

    alert_req = 1'b1 << recov_field.get_lsb_pos();
    csr_wr(.ptr(alert_test_csr), .value(alert_req));
    `uvm_info(`gfn, $sformatf("Force recov alert with alert_test value 0x%0h", alert_req),
              UVM_MEDIUM)

    repeat (50) begin
      cfg.clk_rst_vif.wait_clks(1);
      idx0_seen |= cfg.m_alert_agent_cfg[idx0_name].vif.get_alert();
      idx1_seen |= cfg.m_alert_agent_cfg[idx1_name].vif.get_alert();
    end

    `DV_CHECK_EQ(idx0_seen, 1'b1,
                 $sformatf("recov alert should assert physical alert index 0 (%0s)", idx0_name))
    `DV_CHECK_EQ(idx1_seen, 1'b0,
                 $sformatf("recov alert must not assert physical alert index 1 (%0s)", idx1_name))
  endtask
endclass
EOF

if ! grep -q "${TEST_NAME}_vseq" "${VSEQ_LIST}"; then
  sed -i '/`include "keymgr_stress_all_vseq.sv"/a `include "keymgr_recov_alert_index_vseq.sv"' \
    "${VSEQ_LIST}"
fi

if ! grep -q "${TEST_NAME}_vseq" "${ENV_CORE}"; then
  sed -i '/seq_lib\/keymgr_stress_all_vseq.sv: {is_include_file: true}/a\      - seq_lib/keymgr_recov_alert_index_vseq.sv: {is_include_file: true}' \
    "${ENV_CORE}"
fi

if ! grep -q "name: ${TEST_NAME}" "${SIM_CFG}"; then
  perl -0pi -e 's/\n    \{\n      name: keymgr_stress_all\n      uvm_test_seq: keymgr_stress_all_vseq\n    \}\n/\n    {\n      name: keymgr_recov_alert_index\n      uvm_test_seq: keymgr_recov_alert_index_vseq\n    }\n\n    {\n      name: keymgr_stress_all\n      uvm_test_seq: keymgr_stress_all_vseq\n    }\n/' \
    "${SIM_CFG}"
fi

set +e
timeout 1800s ./util/dvsim/dvsim.py hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --local
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ "${rc}" -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
