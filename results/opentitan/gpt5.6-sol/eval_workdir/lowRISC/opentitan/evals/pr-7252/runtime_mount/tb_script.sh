#!/bin/bash
cd /home/opentitan

set -euo pipefail

TEST_NAME="lc_ctrl_posttrans_no_escalate"
TEST_ROOT="/home/opentitan/.tb_lc_ctrl_posttrans_no_escalate"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "$TEST_ROOT"
mkdir -p "$TEST_ROOT"

cat > "$TEST_ROOT/prim_flop.sv" <<'EOF'
module prim_flop #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = '0
) (
  input clk_i,
  input rst_ni,
  input logic [Width-1:0] d_i,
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

cat > "$TEST_ROOT/prim_lc_sender.sv" <<'EOF'
module prim_lc_sender (
  input                       clk_i,
  input                       rst_ni,
  input  lc_ctrl_pkg::lc_tx_t lc_en_i,
  output lc_ctrl_pkg::lc_tx_t lc_en_o
);
  logic [lc_ctrl_pkg::TxWidth-1:0] lc_en;
  logic [lc_ctrl_pkg::TxWidth-1:0] lc_en_out;

  assign lc_en = lc_ctrl_pkg::TxWidth'(lc_en_i);

  prim_flop #(
    .Width(lc_ctrl_pkg::TxWidth),
    .ResetValue(lc_ctrl_pkg::TxWidth'(lc_ctrl_pkg::Off))
  ) u_prim_flop (
    .clk_i,
    .rst_ni,
    .d_i(lc_en),
    .q_o(lc_en_out)
  );

  assign lc_en_o = lc_ctrl_pkg::lc_tx_t'(lc_en_out);
endmodule
EOF

cat > "$TEST_ROOT/lc_ctrl_signal_decode_wrapper.sv" <<'EOF'
`ifndef ASSERT
`define ASSERT(__name, __prop)
`endif
`ifndef ASSERT_INIT
`define ASSERT_INIT(__name, __prop)
`endif
`include "/home/opentitan/hw/ip/lc_ctrl/rtl/lc_ctrl_signal_decode.sv"
EOF

cat > "$TEST_ROOT/tb.sv" <<'EOF'
module lc_ctrl_posttrans_tb;
  import lc_ctrl_pkg::*;
  import lc_ctrl_state_pkg::*;

  logic clk_i;
  logic rst_ni;
  logic lc_state_valid_i;
  lc_state_e lc_state_i;
  fsm_state_e fsm_state_i;
  lc_tx_t secrets_valid_i;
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
    .fsm_state_i,
    .secrets_valid_i,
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

  task automatic expect_lc_tx(string signal_name, lc_tx_t actual, lc_tx_t expected);
    if (actual !== expected) begin
      $display("TB FAIL: %s expected %0h got %0h", signal_name, expected, actual);
      $fatal(1);
    end
  endtask

  initial begin
    clk_i = 1'b0;
    rst_ni = 1'b0;
    lc_state_valid_i = 1'b1;
    lc_state_i = LcStDev;
    fsm_state_i = ResetSt;
    secrets_valid_i = Off;

    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;

    fsm_state_i = PostTransSt;
    repeat (2) @(posedge clk_i);
    expect_lc_tx("lc_escalate_en_o in PostTransSt", lc_escalate_en_o, Off);
    expect_lc_tx("lc_cpu_en_o in PostTransSt", lc_cpu_en_o, Off);

    fsm_state_i = EscalateSt;
    repeat (2) @(posedge clk_i);
    expect_lc_tx("lc_escalate_en_o in EscalateSt", lc_escalate_en_o, On);

    $display("TB PASS");
    $finish;
  end
endmodule
EOF

set +e
vcs -full64 -sverilog \
  /home/opentitan/hw/ip/prim/rtl/prim_util_pkg.sv \
  /home/opentitan/hw/ip/lc_ctrl/rtl/lc_ctrl_state_pkg.sv \
  /home/opentitan/hw/ip/lc_ctrl/rtl/lc_ctrl_pkg.sv \
  "$TEST_ROOT/prim_flop.sv" \
  "$TEST_ROOT/prim_lc_sender.sv" \
  "$TEST_ROOT/lc_ctrl_signal_decode_wrapper.sv" \
  "$TEST_ROOT/tb.sv" \
  -top lc_ctrl_posttrans_tb \
  -o "$TEST_ROOT/simv" \
  -l "$TEST_ROOT/compile.log"
compile_rc=$?
if [ "$compile_rc" -ne 0 ]; then
  tail -n 80 "$TEST_ROOT/compile.log" || true
  emit_result FAIL
  exit 1
fi

"$TEST_ROOT/simv" -l "$TEST_ROOT/run.log"
sim_rc=$?
set -e

if grep -qx "TB PASS" "$TEST_ROOT/run.log"; then
  emit_result PASS
  exit 0
fi

grep -E "TB FAIL:|Error:|Fatal:" "$TEST_ROOT/run.log" | tail -n 20 || true
if [ "$sim_rc" -ne 0 ]; then
  echo "Simulation exited with code $sim_rc" || true
fi
emit_result FAIL
exit 1
