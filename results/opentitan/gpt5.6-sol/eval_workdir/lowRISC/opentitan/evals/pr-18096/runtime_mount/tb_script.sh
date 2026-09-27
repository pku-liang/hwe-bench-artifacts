#!/bin/bash
cd /home/opentitan || exit 1
set -uo pipefail
set +e

TEST_NAME="csrng_cmd_stage_fips_retention"
TB_DIR="/home/opentitan/.tb_csrng_cmd_stage_fips"
COMPILE_LOG="$TB_DIR/compile.log"
SIM_LOG="$TB_DIR/sim.log"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/tb_entropy_src_pkg.sv" <<'SV'
package entropy_src_pkg;
  parameter int unsigned FIPS_BUS_WIDTH = 1;
endpackage
SV

cat > "$TB_DIR/tb_macros.svh" <<'SVH'
`ifndef TB_MACROS_SVH
`define TB_MACROS_SVH
`define ASSERT(__name, __prop)
`define PRIM_FLOP_SPARSE_FSM(__inst, __d, __q, __type, __reset) \
  always_ff @(posedge clk_i or negedge rst_ni) begin \
    if (!rst_ni) begin \
      __q <= __reset; \
    end else begin \
      __q <= __d; \
    end \
  end
`endif
SVH

cat > "$TB_DIR/prim_stubs.sv" <<'SV'
module prim_count #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = '0
) (
  input  logic             clk_i,
  input  logic             rst_ni,
  input  logic             clr_i,
  input  logic             set_i,
  input  logic [Width-1:0] set_cnt_i,
  input  logic             incr_en_i,
  input  logic             decr_en_i,
  input  logic [Width-1:0] step_i,
  output logic [Width-1:0] cnt_o,
  output logic [Width-1:0] cnt_next_o,
  output logic             err_o
);
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      cnt_o <= ResetValue;
    end else if (clr_i) begin
      cnt_o <= ResetValue;
    end else if (set_i) begin
      cnt_o <= set_cnt_i;
    end else if (incr_en_i) begin
      cnt_o <= cnt_o + step_i;
    end else if (decr_en_i) begin
      cnt_o <= cnt_o - step_i;
    end
  end

  assign cnt_next_o = cnt_o;
  assign err_o = 1'b0;
endmodule

module prim_fifo_sync #(
  parameter int Width = 1,
  parameter bit Pass = 1'b0,
  parameter int Depth = 4,
  parameter bit OutputZeroIfEmpty = 1'b1
) (
  input  logic                          clk_i,
  input  logic                          rst_ni,
  input  logic                          clr_i,
  input  logic                          wvalid_i,
  output logic                          wready_o,
  input  logic [Width-1:0]              wdata_i,
  output logic                          rvalid_o,
  input  logic                          rready_i,
  output logic [Width-1:0]              rdata_o,
  output logic                          full_o,
  output logic [$clog2(Depth+1)-1:0]    depth_o,
  output logic                          err_o
);
  localparam int PtrWidth = (Depth > 1) ? $clog2(Depth) : 1;

  logic [Width-1:0] mem [0:Depth-1];
  logic [PtrWidth-1:0] rd_ptr_q;
  logic [PtrWidth-1:0] wr_ptr_q;
  logic [Width-1:0] last_rdata_q;
  logic [$clog2(Depth+1)-1:0] count_q;

  assign wready_o = (count_q != Depth);
  assign rvalid_o = (count_q != 0);
  assign full_o = (count_q == Depth);
  assign depth_o = count_q;
  assign err_o = (wvalid_i && full_o) || (rready_i && !rvalid_o);
  assign rdata_o = rvalid_o ? mem[rd_ptr_q] : (OutputZeroIfEmpty ? '0 : last_rdata_q);

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rd_ptr_q <= '0;
      wr_ptr_q <= '0;
      count_q <= '0;
      last_rdata_q <= '0;
    end else if (clr_i) begin
      rd_ptr_q <= '0;
      wr_ptr_q <= '0;
      count_q <= '0;
      last_rdata_q <= '0;
    end else begin
      if (wvalid_i && !full_o) begin
        mem[wr_ptr_q] <= wdata_i;
        if (Depth > 1) begin
          wr_ptr_q <= (wr_ptr_q == Depth - 1) ? '0 : (wr_ptr_q + 1'b1);
        end
      end

      if (rready_i && rvalid_o) begin
        last_rdata_q <= mem[rd_ptr_q];
        if (Depth > 1) begin
          rd_ptr_q <= (rd_ptr_q == Depth - 1) ? '0 : (rd_ptr_q + 1'b1);
        end
      end

      case ({wvalid_i && !full_o, rready_i && rvalid_o})
        2'b10: count_q <= count_q + 1'b1;
        2'b01: count_q <= count_q - 1'b1;
        default: count_q <= count_q;
      endcase
    end
  end
endmodule
SV

cat > "$TB_DIR/dut_wrap.sv" <<'SV'
`include "/home/opentitan/.tb_csrng_cmd_stage_fips/tb_macros.svh"
`include "/home/opentitan/hw/ip/csrng/rtl/csrng_cmd_stage.sv"
SV

cat > "$TB_DIR/tb.sv" <<'SV'
module tb;
  import csrng_pkg::*;

  localparam logic [127:0] ExpBus = 128'h0123_4567_89ab_cdef_fedc_ba98_7654_3210;

  logic clk_i;
  logic rst_ni;
  logic cs_enable_i;
  logic cmd_stage_vld_i;
  logic [3:0] cmd_stage_shid_i;
  logic [31:0] cmd_stage_bus_i;
  logic cmd_stage_rdy_o;
  logic cmd_arb_req_o;
  logic cmd_arb_sop_o;
  logic cmd_arb_mop_o;
  logic cmd_arb_eop_o;
  logic cmd_arb_gnt_i;
  logic [31:0] cmd_arb_bus_o;
  logic cmd_ack_i;
  logic cmd_ack_sts_i;
  logic cmd_stage_ack_o;
  logic cmd_stage_ack_sts_o;
  logic genbits_vld_i;
  logic [127:0] genbits_bus_i;
  logic genbits_fips_i;
  logic genbits_vld_o;
  logic genbits_rdy_i;
  logic [127:0] genbits_bus_o;
  logic genbits_fips_o;
  logic [2:0] cmd_stage_sfifo_cmd_err_o;
  logic [2:0] cmd_stage_sfifo_genbits_err_o;
  logic cmd_gen_cnt_err_o;
  logic cmd_stage_sm_err_o;

  csrng_cmd_stage dut (
    .clk_i,
    .rst_ni,
    .cs_enable_i,
    .cmd_stage_vld_i,
    .cmd_stage_shid_i,
    .cmd_stage_bus_i,
    .cmd_stage_rdy_o,
    .cmd_arb_req_o,
    .cmd_arb_sop_o,
    .cmd_arb_mop_o,
    .cmd_arb_eop_o,
    .cmd_arb_gnt_i,
    .cmd_arb_bus_o,
    .cmd_ack_i,
    .cmd_ack_sts_i,
    .cmd_stage_ack_o,
    .cmd_stage_ack_sts_o,
    .genbits_vld_i,
    .genbits_bus_i,
    .genbits_fips_i,
    .genbits_vld_o,
    .genbits_rdy_i,
    .genbits_bus_o,
    .genbits_fips_o,
    .cmd_stage_sfifo_cmd_err_o,
    .cmd_stage_sfifo_genbits_err_o,
    .cmd_gen_cnt_err_o,
    .cmd_stage_sm_err_o
  );

  initial clk_i = 1'b0;
  always #5 clk_i = ~clk_i;

  task automatic check_true(input logic cond, input string msg);
    if (!cond) begin
      $fatal(1, "%s", msg);
    end
  endtask

  initial begin
    rst_ni = 1'b0;
    cs_enable_i = 1'b0;
    cmd_stage_vld_i = 1'b0;
    cmd_stage_shid_i = '0;
    cmd_stage_bus_i = '0;
    cmd_arb_gnt_i = 1'b0;
    cmd_ack_i = 1'b0;
    cmd_ack_sts_i = 1'b0;
    genbits_vld_i = 1'b0;
    genbits_bus_i = '0;
    genbits_fips_i = 1'b0;
    genbits_rdy_i = 1'b0;

    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;
    cs_enable_i = 1'b1;

    @(posedge clk_i);
    genbits_bus_i = ExpBus;
    genbits_fips_i = 1'b1;
    genbits_vld_i = 1'b1;

    @(posedge clk_i);
    genbits_vld_i = 1'b0;
    genbits_bus_i = '0;
    genbits_fips_i = 1'b0;

    @(negedge clk_i);
    check_true(genbits_vld_o === 1'b1, "genbits_vld_o did not assert after push");
    check_true(genbits_bus_o === ExpBus, "genbits_bus_o mismatch while valid");
    check_true(genbits_fips_o === 1'b1, "genbits_fips_o mismatch while valid");

    genbits_rdy_i = 1'b1;
    @(posedge clk_i);
    genbits_rdy_i = 1'b0;

    @(negedge clk_i);
    check_true(genbits_vld_o === 1'b0, "genbits_vld_o should deassert after pop");
    check_true(genbits_bus_o === ExpBus, "genbits_bus_o should retain last value after pop");
    check_true(genbits_fips_o === 1'b1, "genbits_fips_o should retain last value after pop");

    $display("TB_PASS");
    $finish;
  end
endmodule
SV

timeout 1200s vcs -full64 -sverilog \
  "$TB_DIR/tb_entropy_src_pkg.sv" \
  "/home/opentitan/hw/ip/csrng/rtl/csrng_pkg.sv" \
  "$TB_DIR/prim_stubs.sv" \
  "$TB_DIR/dut_wrap.sv" \
  "$TB_DIR/tb.sv" \
  -top tb \
  -o "$TB_DIR/simv" \
  -l "$COMPILE_LOG"
compile_rc=$?

sim_rc=1
if [ $compile_rc -eq 0 ]; then
  timeout 300s "$TB_DIR/simv" -l "$SIM_LOG"
  sim_rc=$?
fi

if [ $compile_rc -eq 0 ] && [ $sim_rc -eq 0 ] && grep -q "TB_PASS" "$SIM_LOG"; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

if [ $compile_rc -ne 0 ] && [ -f "$COMPILE_LOG" ]; then
  tail -n 200 "$COMPILE_LOG"
elif [ -f "$SIM_LOG" ]; then
  tail -n 200 "$SIM_LOG"
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: $TEST_NAME ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
