#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="keccak_round_waits_for_rand_valid"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
STATUS_FILE="${TB_DIR}/sim.status"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}/stubs"

cat > "${TB_DIR}/stubs/prim_assert.sv" <<'SV'
`ifndef PRIM_ASSERT_SV
`define PRIM_ASSERT_SV
`define ASSERT_INIT(__name, __expr)
`define ASSERT(__name, __expr, __clk, __rst)
`define ASSUME(__name, __expr, __clk, __rst)
`define ASSERT_STATIC_IN_PACKAGE(__name, __expr)
`define ASSERT_KNOWN(__name, __sig)
`define PRIM_FLOP_SPARSE_FSM(__inst, __d, __q, __type, __reset) \
  always_ff @(posedge clk_i or negedge rst_ni) begin \
    if (!rst_ni) __q <= __reset; \
    else __q <= __d; \
  end
`endif
SV

cat > "${TB_DIR}/stubs/prim_mubi_pkg.sv" <<'SV'
package prim_mubi_pkg;
  parameter int MuBi4Width = 4;
  typedef enum logic [MuBi4Width-1:0] {
    MuBi4True = 4'h6,
    MuBi4False = 4'h9
  } mubi4_t;
endpackage
SV

cat > "${TB_DIR}/stubs/lc_ctrl_pkg.sv" <<'SV'
package lc_ctrl_pkg;
  parameter int TxWidth = 4;
  typedef enum logic [TxWidth-1:0] {
    On = 4'b0101,
    Off = 4'b1010
  } lc_tx_t;

  function automatic logic lc_tx_test_true_loose(lc_tx_t val);
    return Off != val;
  endfunction : lc_tx_test_true_loose
endpackage
SV

cat > "${TB_DIR}/stubs/prim_count_pkg.sv" <<'SV'
package prim_count_pkg;
  typedef enum logic [0:0] {
    CrossCnt = 1'b0
  } prim_count_style_e;
endpackage
SV

cat > "${TB_DIR}/stubs/prim_sec_anchor_buf.sv" <<'SV'
module prim_sec_anchor_buf #(
  parameter int Width = 1
) (
  input  logic [Width-1:0] in_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in_i;
endmodule
SV

cat > "${TB_DIR}/stubs/prim_count.sv" <<'SV'
module prim_count
  import prim_count_pkg::*;
#(
  parameter int Width = 2,
  parameter bit OutSelDnCnt = 1'b0,
  parameter prim_count_style_e CntStyle = CrossCnt
) (
  input  logic             clk_i,
  input  logic             rst_ni,
  input  logic             clr_i,
  input  logic             set_i,
  input  logic [Width-1:0] set_cnt_i,
  input  logic             en_i,
  input  logic [Width-1:0] step_i,
  output logic [Width-1:0] cnt_o,
  output logic             err_o
);
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni || clr_i || set_i) begin
      cnt_o <= '0;
    end else if (en_i) begin
      cnt_o <= cnt_o + step_i;
    end
  end

  assign err_o = 1'b0;
endmodule
SV

cat > "${TB_DIR}/stubs/keccak_2share.sv" <<'SV'
module keccak_2share
  import prim_mubi_pkg::*;
#(
  parameter int Width = 1600,
  parameter bit EnMasking = 1'b0,
  localparam int Share = EnMasking ? 2 : 1,
  localparam int W = Width / 25,
  localparam int L = $clog2(W),
  localparam int MaxRound = 12 + 2 * L,
  localparam int RndW = $clog2(MaxRound + 1)
) (
  input  logic               clk_i,
  input  logic               rst_ni,
  input  logic [RndW-1:0]    rnd_i,
  input  mubi4_t             phase_sel_i,
  input  logic [1:0]         cycle_i,
  input  logic [Width/2-1:0] rand_i,
  input  logic [Width-1:0]   s_i [Share],
  output logic [Width-1:0]   s_o [Share]
);
  assign s_o = s_i;
endmodule
SV

cat > "${TB_DIR}/tb.sv" <<'SV'
`timescale 1ns/1ps

module tb;
  import prim_mubi_pkg::*;
  import lc_ctrl_pkg::*;

  localparam int Width = 800;
  localparam int DInWidth = 64;
  localparam int Share = 2;
  localparam int DInAddr = $clog2(Width / DInWidth);
  localparam string StatusFile = "sim.status";

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;
  logic valid_i = 1'b0;
  logic [DInAddr-1:0] addr_i = '0;
  logic [DInWidth-1:0] data_i [Share];
  logic ready_o;
  logic run_i = 1'b0;
  logic rand_valid_i = 1'b0;
  logic rand_early_i = 1'b0;
  logic [Width/2-1:0] rand_data_i = '0;
  logic rand_consumed_o;
  logic complete_o;
  logic [Width-1:0] state_o [Share];
  lc_tx_t lc_escalate_en_i = Off;
  logic sparse_fsm_error_o;
  logic round_count_error_o;
  logic clear_i = 1'b0;

  bit saw_resume_pulse = 1'b0;

  keccak_round #(
    .Width(Width),
    .EnMasking(1'b1)
  ) dut (
    .clk_i,
    .rst_ni,
    .valid_i,
    .addr_i,
    .data_i,
    .ready_o,
    .run_i,
    .rand_valid_i,
    .rand_early_i,
    .rand_data_i,
    .rand_consumed_o,
    .complete_o,
    .state_o,
    .lc_escalate_en_i,
    .sparse_fsm_error_o,
    .round_count_error_o,
    .clear_i
  );

  always #5 clk_i = ~clk_i;

  always @(rand_consumed_o) begin
    if (rand_valid_i && rand_consumed_o === 1'b1) begin
      saw_resume_pulse = 1'b1;
    end
  end

  task automatic write_status(input string status);
    int fd;
    begin
      fd = $fopen(StatusFile, "w");
      if (fd) begin
        $fdisplay(fd, "%s", status);
        $fclose(fd);
      end
    end
  endtask

  task automatic fail(input string msg);
    begin
      $display("TB_FAIL: %s", msg);
      write_status("FAIL");
      $fatal(1);
    end
  endtask

  task automatic pass(input string msg);
    begin
      $display("TB_PASS: %s", msg);
      write_status("PASS");
      $finish;
    end
  endtask

  initial begin
    data_i[0] = '0;
    data_i[1] = '0;
    write_status("START");

    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;

    run_i = 1'b1;
    rand_valid_i = 1'b1;
    @(posedge clk_i);
    run_i = 1'b0;
    @(posedge clk_i);
    rand_valid_i = 1'b0;
    saw_resume_pulse = 1'b0;
    #1;
    if (rand_consumed_o !== 1'b1) begin
      fail("Phase2Cycle1 did not consume randomness before the stall point");
    end

    @(posedge clk_i);
    #1;
    if (rand_consumed_o !== 1'b0) begin
      fail("rand_consumed_o asserted while rand_valid_i was low");
    end
    if (complete_o !== 1'b0) begin
      fail("complete_o asserted before fresh randomness returned");
    end

    repeat (2) @(posedge clk_i);
    #1;
    if (rand_consumed_o !== 1'b0) begin
      fail("keccak_round continued consuming randomness while rand_valid_i stayed low");
    end

    rand_valid_i = 1'b1;
    for (int i = 0; i < 4; i++) begin
      #1;
      if (saw_resume_pulse) begin
        i = 4;
      end else begin
        @(posedge clk_i);
      end
    end
    if (!saw_resume_pulse) begin
      fail("keccak_round did not resume consuming randomness after rand_valid_i returned");
    end

    repeat (120) begin
      @(posedge clk_i);
      #1;
      if (complete_o === 1'b1) begin
        pass("keccak_round waits for rand_valid_i before consuming new randomness");
      end
    end

    fail("timed out waiting for keccak_round to complete after randomness resumed");
  end
endmodule
SV

set +e
timeout --preserve-status 1800 vcs -full64 -sverilog -timescale=1ns/1ps \
  +incdir+"${TB_DIR}/stubs" \
  "${TB_DIR}/stubs/prim_mubi_pkg.sv" \
  "${TB_DIR}/stubs/lc_ctrl_pkg.sv" \
  "${TB_DIR}/stubs/prim_count_pkg.sv" \
  "${TB_DIR}/stubs/prim_sec_anchor_buf.sv" \
  "${TB_DIR}/stubs/prim_count.sv" \
  "${TB_DIR}/stubs/keccak_2share.sv" \
  hw/ip/kmac/rtl/sha3_pkg.sv \
  hw/ip/kmac/rtl/keccak_round.sv \
  "${TB_DIR}/tb.sv" \
  -top tb \
  -o "${TB_DIR}/simv" \
  -l "${TB_DIR}/compile.log"
compile_rc=$?
set -e

if [[ "${compile_rc}" -ne 0 ]]; then
  tail -n 80 "${TB_DIR}/compile.log" || true
  emit_result FAIL
  exit 1
fi

rm -f "${STATUS_FILE}"

set +e
(
  cd "${TB_DIR}"
  timeout --preserve-status 1800 ./simv -l run.log
)
sim_rc=$?
set -e

if [[ "${sim_rc}" -eq 124 ]]; then
  tail -n 80 "${TB_DIR}/run.log" || true
  emit_result FAIL
  exit 1
fi

sim_status=""
if [[ -f "${STATUS_FILE}" ]]; then
  sim_status="$(tr -d '\r\n' < "${STATUS_FILE}")"
fi

if [[ "${sim_status}" == "PASS" ]]; then
  emit_result PASS
  exit 0
fi

tail -n 80 "${TB_DIR}/run.log" || true
emit_result FAIL
exit 1
