#!/bin/bash
set -uo pipefail

cd /home/opentitan

TEST_NAME="entropy_src_main_sm_startup_delay"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

report_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

cat > "$TB_DIR/prim_flop.sv" <<'EOF'
module prim_flop #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = '0
) (
  input logic clk_i,
  input logic rst_ni,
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

cat > "$TB_DIR/tb.sv" <<'EOF'
`timescale 1ns/1ps

module tb;
  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;

  logic enable_i = 1'b0;
  logic ht_done_pulse_i = 1'b0;
  logic ht_fail_pulse_i = 1'b0;
  logic alert_thresh_fail_i = 1'b0;
  logic sfifo_esfinal_full_i = 1'b0;
  logic bypass_mode_i = 1'b0;
  logic main_stage_rdy_i = 1'b0;
  logic bypass_stage_rdy_i = 1'b0;
  logic sha3_state_vld_i = 1'b0;
  logic cs_aes_halt_ack_i = 1'b0;

  logic rst_alert_cntr_o;
  logic rst_bypass_mode_o;
  logic main_stage_pop_o;
  logic bypass_stage_pop_o;
  logic sha3_start_o;
  logic sha3_process_o;
  logic sha3_done_o;
  logic cs_aes_halt_req_o;
  logic main_sm_alert_o;
  logic main_sm_idle_o;
  logic [7:0] main_sm_state_o;
  logic main_sm_err_o;

  entropy_src_main_sm dut (
    .clk_i,
    .rst_ni,
    .enable_i,
    .ht_done_pulse_i,
    .ht_fail_pulse_i,
    .alert_thresh_fail_i,
    .sfifo_esfinal_full_i,
    .rst_alert_cntr_o,
    .bypass_mode_i,
    .rst_bypass_mode_o,
    .main_stage_rdy_i,
    .bypass_stage_rdy_i,
    .sha3_state_vld_i,
    .main_stage_pop_o,
    .bypass_stage_pop_o,
    .sha3_start_o,
    .sha3_process_o,
    .sha3_done_o,
    .cs_aes_halt_req_o,
    .cs_aes_halt_ack_i,
    .main_sm_alert_o,
    .main_sm_idle_o,
    .main_sm_state_o,
    .main_sm_err_o
  );

  always #5 clk_i = ~clk_i;

  task automatic tick;
    @(posedge clk_i);
    #1;
  endtask

  task automatic fail(input string msg);
    begin
      $display("TB_FAIL: %s", msg);
      $finish;
    end
  endtask

  initial begin
    repeat (2) tick();

    rst_ni = 1'b1;
    enable_i = 1'b1;

    tick();
    if (sha3_start_o !== 1'b1) begin
      fail("Expected sha3_start_o in StartupHTStart");
    end

    tick();
    if (cs_aes_halt_req_o !== 1'b0) begin
      fail("Unexpected halt request before any startup pass");
    end

    ht_done_pulse_i = 1'b1;
    tick();
    ht_done_pulse_i = 1'b0;
    if (cs_aes_halt_req_o !== 1'b0) begin
      fail("Unexpected halt request after first startup pass");
    end

    ht_done_pulse_i = 1'b1;
    tick();
    ht_done_pulse_i = 1'b0;
    if (cs_aes_halt_req_o !== 1'b0) begin
      fail("Missing delay cycle between final startup pass and Sha3Prep");
    end

    tick();
    if (cs_aes_halt_req_o !== 1'b1) begin
      fail("Expected halt request after the inserted delay cycle");
    end

    cs_aes_halt_ack_i = 1'b1;
    tick();
    cs_aes_halt_ack_i = 1'b0;
    if (sha3_process_o !== 1'b1) begin
      fail("Expected sha3_process_o after halt acknowledgement");
    end

    $display("TB_PASS");
    $finish;
  end
endmodule
EOF

cat > "$TB_DIR/files.f" <<EOF
+incdir+/home/opentitan/hw/ip/prim/rtl
$TB_DIR/prim_flop.sv
/home/opentitan/hw/ip/prim/rtl/prim_sparse_fsm_flop.sv
/home/opentitan/hw/ip/entropy_src/rtl/entropy_src_main_sm.sv
$TB_DIR/tb.sv
EOF

vcs -full64 -sverilog -timescale=1ns/1ps -top tb \
  -Mdir="$TB_DIR/csrc" \
  -o "$TB_DIR/simv" \
  -f "$TB_DIR/files.f" \
  -l "$TB_DIR/compile.log"
compile_rc=$?
if [[ $compile_rc -ne 0 ]]; then
  report_result "FAIL"
  exit $compile_rc
fi

"$TB_DIR/simv" -l "$TB_DIR/run.log"
run_rc=$?
# VCS may return zero even when the testbench terminates through a failure path.
if [[ $run_rc -eq 0 ]] && grep -q "^TB_PASS$" "$TB_DIR/run.log" && ! grep -q "^TB_FAIL:" "$TB_DIR/run.log"; then
  report_result "PASS"
  exit 0
fi

report_result "FAIL"
if [[ $run_rc -eq 0 ]]; then
  exit 1
fi
exit "$run_rc"
