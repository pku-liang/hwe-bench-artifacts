#!/bin/bash
cd /home/opentitan || exit 1
set -u -o pipefail

TEST_NAME="lc_ctrl_iso_part_dev_read_disabled"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
PASS_STAMP="${TB_DIR}/pass.stamp"
COMPILE_LOG="${TB_DIR}/compile.log"
SIM_LOG="${TB_DIR}/sim.log"
SIMV="${TB_DIR}/simv"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

fail() {
  local message="$1"
  local log_path="${2:-}"
  local rc="${3:-1}"

  echo "[ERROR] ${message}"
  if [[ -n "${log_path}" && -f "${log_path}" ]]; then
    tail -n 200 "${log_path}" || true
  fi
  emit_result "FAIL"
  exit "${rc}"
}

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/prim_flop.sv" <<'EOF'
module prim_flop #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = 0
) (
  input                    clk_i,
  input                    rst_ni,
  input        [Width-1:0] d_i,
  output logic [Width-1:0] q_o
);
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      q_o <= ResetValue;
    end else begin
      q_o <= d_i;
    end
  end
endmodule
EOF

cat > "${TB_DIR}/tb.sv" <<'EOF'
`timescale 1ns/1ps

module tb;
  import lc_ctrl_pkg::*;
  import lc_ctrl_state_pkg::*;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;
  logic lc_state_valid_i = 1'b1;
  lc_state_e lc_state_i = LcStDev;
  lc_id_state_e lc_id_state_i = LcIdBlank;
  fsm_state_e fsm_state_i = IdleSt;
  string pass_stamp_path = "__PASS_STAMP__";

  lc_tx_t lc_test_or_rma_o;
  lc_tx_t lc_dft_en_o;
  lc_tx_t lc_nvm_debug_en_o;
  lc_tx_t lc_hw_debug_en_o;
  lc_tx_t lc_cpu_en_o;
  lc_tx_t lc_creator_seed_sw_rw_en_o;
  lc_tx_t lc_owner_seed_sw_rw_en_o;
  lc_tx_t lc_iso_part_sw_rd_en_o;
  lc_tx_t lc_iso_part_sw_wr_en_o;
  lc_tx_t lc_seed_hw_rd_en_o;
  lc_tx_t lc_keymgr_en_o;
  lc_tx_t lc_escalate_en_o;
  lc_keymgr_div_t lc_keymgr_div_o;

  lc_ctrl_signal_decode dut (
    .clk_i,
    .rst_ni,
    .lc_state_valid_i,
    .lc_state_i,
    .lc_id_state_i,
    .fsm_state_i,
    .lc_test_or_rma_o,
    .lc_dft_en_o,
    .lc_nvm_debug_en_o,
    .lc_hw_debug_en_o,
    .lc_cpu_en_o,
    .lc_creator_seed_sw_rw_en_o,
    .lc_owner_seed_sw_rw_en_o,
    .lc_iso_part_sw_rd_en_o,
    .lc_iso_part_sw_wr_en_o,
    .lc_seed_hw_rd_en_o,
    .lc_keymgr_en_o,
    .lc_escalate_en_o,
    .lc_keymgr_div_o
  );

  always #5 clk_i = ~clk_i;

  task automatic expect_tx(
    input string signal_name,
    input lc_tx_t actual,
    input lc_tx_t expected
  );
    if (actual !== expected) begin
      $error("%s expected %b, got %b", signal_name, expected, actual);
      $fatal(1);
    end
  endtask

  initial begin
    int fd;

    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;

    repeat (3) @(posedge clk_i);
    expect_tx("dev.iso_part_sw_rd", lc_iso_part_sw_rd_en_o, Off);
    expect_tx("dev.iso_part_sw_wr", lc_iso_part_sw_wr_en_o, On);
    expect_tx("dev.owner_seed_sw_rw", lc_owner_seed_sw_rw_en_o, On);
    expect_tx("dev.hw_debug", lc_hw_debug_en_o, On);

    lc_state_i = LcStProd;
    repeat (3) @(posedge clk_i);
    expect_tx("prod.iso_part_sw_rd", lc_iso_part_sw_rd_en_o, On);
    expect_tx("prod.iso_part_sw_wr", lc_iso_part_sw_wr_en_o, On);
    expect_tx("prod.cpu_en", lc_cpu_en_o, On);

    fd = $fopen(pass_stamp_path, "w");
    if (fd == 0) begin
      $fatal(1, "failed to open %s", pass_stamp_path);
    end
    $fwrite(fd, "PASS\n");
    $fclose(fd);

    $display("TB_PASS");
    $finish;
  end
endmodule
EOF

sed -i "s#__PASS_STAMP__#${PASS_STAMP}#g" "${TB_DIR}/tb.sv"

cat > "${TB_DIR}/files.f" <<EOF
+incdir+/home/opentitan/hw/ip/prim/rtl
/home/opentitan/hw/ip/prim/rtl/prim_util_pkg.sv
/home/opentitan/hw/ip/lc_ctrl/rtl/lc_ctrl_state_pkg.sv
/home/opentitan/hw/ip/lc_ctrl/rtl/lc_ctrl_pkg.sv
/home/opentitan/hw/ip/prim/rtl/prim_assert.sv
${TB_DIR}/prim_flop.sv
/home/opentitan/hw/ip/prim/rtl/prim_lc_sender.sv
/home/opentitan/hw/ip/lc_ctrl/rtl/lc_ctrl_signal_decode.sv
${TB_DIR}/tb.sv
EOF

timeout 600 vcs -full64 -sverilog -timescale=1ns/1ps -assert svaext \
  -f "${TB_DIR}/files.f" \
  -top tb \
  -l "${COMPILE_LOG}" \
  -Mdir="${TB_DIR}/csrc" \
  -o "${SIMV}"
rc=$?
if [[ "${rc}" -ne 0 ]]; then
  fail "VCS compile failed with rc=${rc}" "${COMPILE_LOG}" "${rc}"
fi

timeout 300 "${SIMV}" -l "${SIM_LOG}"
rc=$?
if [[ "${rc}" -ne 0 ]]; then
  fail "Simulation failed with rc=${rc}" "${SIM_LOG}" "${rc}"
fi

if [[ ! -f "${PASS_STAMP}" ]]; then
  fail "Simulation completed without pass stamp" "${SIM_LOG}" 1
fi

tail -n 40 "${SIM_LOG}" || true
emit_result "PASS"
exit 0