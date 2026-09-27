#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="entropy_src_bucket_window_wrap"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/prim_wrappers.sv" <<'EOF'
module prim_buf #(
  parameter int Width = 1
) (
  input  [Width-1:0] in_i,
  output [Width-1:0] out_o
);
  prim_generic_buf #(
    .Width(Width)
  ) u_impl (
    .in_i(in_i),
    .out_o(out_o)
  );
endmodule

module prim_flop #(
  parameter int               Width      = 1,
  parameter logic [Width-1:0] ResetValue = '0
) (
  input                    clk_i,
  input                    rst_ni,
  input        [Width-1:0] d_i,
  output logic [Width-1:0] q_o
);
  prim_generic_flop #(
    .Width(Width),
    .ResetValue(ResetValue)
  ) u_impl (
    .clk_i(clk_i),
    .rst_ni(rst_ni),
    .d_i(d_i),
    .q_o(q_o)
  );
endmodule
EOF

cat > "$TB_DIR/tb.sv" <<'EOF'
`timescale 1ns/1ps

module tb;
  localparam int RegWidth = 16;
  localparam int RngBusWidth = 4;
  localparam logic [RegWidth-1:0] Threshold = 16'd10;
  localparam logic [RegWidth-1:0] ExpectedCount = 16'd11;
  localparam logic [RngBusWidth-1:0] RepeatedSymbol = 4'hf;

  logic clk_i;
  logic rst_ni;
  logic [RngBusWidth-1:0] entropy_bit_i;
  logic entropy_bit_vld_i;
  logic clear_i;
  logic active_i;
  logic [RegWidth-1:0] thresh_i;
  logic window_wrap_pulse_i;
  logic [RegWidth-1:0] test_cnt_o;
  logic test_fail_pulse_o;
  logic count_err_o;

  entropy_src_bucket_ht #(
    .RegWidth(RegWidth),
    .RngBusWidth(RngBusWidth)
  ) dut (
    .clk_i(clk_i),
    .rst_ni(rst_ni),
    .entropy_bit_i(entropy_bit_i),
    .entropy_bit_vld_i(entropy_bit_vld_i),
    .clear_i(clear_i),
    .active_i(active_i),
    .thresh_i(thresh_i),
    .window_wrap_pulse_i(window_wrap_pulse_i),
    .test_cnt_o(test_cnt_o),
    .test_fail_pulse_o(test_fail_pulse_o),
    .count_err_o(count_err_o)
  );

  always #5 clk_i = ~clk_i;

  task automatic send_symbol(input logic [RngBusWidth-1:0] symbol);
    begin
      @(negedge clk_i);
      entropy_bit_i = symbol;
      entropy_bit_vld_i = 1'b1;
      window_wrap_pulse_i = 1'b0;
      @(negedge clk_i);
      entropy_bit_vld_i = 1'b0;
    end
  endtask

  initial begin
    clk_i = 1'b0;
    rst_ni = 1'b0;
    entropy_bit_i = '0;
    entropy_bit_vld_i = 1'b0;
    clear_i = 1'b0;
    active_i = 1'b0;
    thresh_i = Threshold;
    window_wrap_pulse_i = 1'b0;

    repeat (2) @(negedge clk_i);
    rst_ni = 1'b1;
    active_i = 1'b1;

    repeat (11) begin
      send_symbol(RepeatedSymbol);
    end

    window_wrap_pulse_i = 1'b1;
    #1;

    if (count_err_o !== 1'b0) begin
      $display("TB_CHECK: FAIL count_err_o asserted unexpectedly");
      $fatal(2, "count_err_o asserted unexpectedly");
    end

    if (test_cnt_o !== ExpectedCount) begin
      $display("TB_CHECK: FAIL expected test_cnt_o=%0d, got %0d", ExpectedCount, test_cnt_o);
      $fatal(2, "expected test_cnt_o=%0d, got %0d", ExpectedCount, test_cnt_o);
    end

    if (test_fail_pulse_o !== 1'b1) begin
      $display("TB_CHECK: FAIL expected test_fail_pulse_o to assert when wrap follows the threshold-crossing sample");
      $fatal(2, "expected test_fail_pulse_o to assert when wrap follows the threshold-crossing sample");
    end

    @(negedge clk_i);
    window_wrap_pulse_i = 1'b0;
    #1;

    $display("TB_CHECK: PASS bucket health test flags the window-ending threshold crossing");
    $finish;
  end
endmodule
EOF

rc=0
sim_pass=0
set +e
vcs +warn=noLNX_OS_VERUN +define+SYNTHESIS -full64 -sverilog -timescale=1ns/1ps \
  +incdir+/home/opentitan/hw/ip/prim/rtl \
  /home/opentitan/hw/ip/prim/rtl/prim_assert.sv \
  /home/opentitan/hw/ip/prim/rtl/prim_count_pkg.sv \
  /home/opentitan/hw/ip/prim/rtl/prim_util_pkg.sv \
  /home/opentitan/hw/ip/prim_generic/rtl/prim_generic_buf.sv \
  /home/opentitan/hw/ip/prim_generic/rtl/prim_generic_flop.sv \
  "$TB_DIR/prim_wrappers.sv" \
  /home/opentitan/hw/ip/prim/rtl/prim_count.sv \
  /home/opentitan/hw/ip/entropy_src/rtl/entropy_src_comparator_tree.sv \
  /home/opentitan/hw/ip/entropy_src/rtl/entropy_src_bucket_ht.sv \
  "$TB_DIR/tb.sv" \
  -top tb \
  -o "$TB_DIR/simv" \
  -l "$TB_DIR/compile.log"
rc=$?

if [ "$rc" -eq 0 ]; then
  "$TB_DIR/simv" -l "$TB_DIR/run.log"
  sim_rc=$?
  if [ "$sim_rc" -eq 0 ] && grep -q "TB_CHECK: PASS" "$TB_DIR/run.log"; then
    sim_pass=1
    rc=0
  else
    rc=1
  fi
fi
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
