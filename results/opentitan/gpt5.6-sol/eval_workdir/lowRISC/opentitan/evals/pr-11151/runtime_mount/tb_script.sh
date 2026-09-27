#!/bin/bash
cd /home/opentitan
set +e

TEST_NAME="flash_ctrl_erase_suspend_split_monitor"
TB_DIR="/home/opentitan/.tb_flash_ctrl_erase_suspend_case"
BIND_FILE="${TB_DIR}/prim_generic_flash_bank_suspend_bind.sv"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${BIND_FILE}" <<'EOF'
module prim_generic_flash_bank_suspend_monitor (
  input logic clk_i,
  input logic rst_ni,
  input logic erase_suspend_req_i,
  input logic done_o
);
  always_ff @(posedge clk_i) begin
    if (rst_ni && erase_suspend_req_i && done_o) begin
      $fatal(1, "erase suspend request completed in the same cycle");
    end
  end
endmodule

bind prim_generic_flash_bank prim_generic_flash_bank_suspend_monitor u_prim_generic_flash_bank_suspend_monitor (.*);
EOF

./util/dvsim/dvsim.py \
  hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson \
  -i flash_ctrl_erase_suspend \
  -t vcs \
  --fixed-seed=2 \
  --scratch-root "${TB_DIR}" \
  --purge \
  --build-opts "${BIND_FILE}"
rc=$?

if [[ ${rc} -eq 0 ]]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit "${rc}"
