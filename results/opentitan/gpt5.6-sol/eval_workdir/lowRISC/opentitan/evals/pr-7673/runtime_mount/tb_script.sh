#!/bin/bash
cd /home/opentitan || exit 1
set -uo pipefail

TB_DIR=/home/opentitan/.tb_keymgr_ctrl_masking
TEST_NAME=keymgr_ctrl_kmac_masking_share1_zero

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/stubs.sv" <<'EOF'
package prim_util_pkg;
  function automatic int vbits(input int value);
    int tmp;
    begin
      if (value <= 1) return 1;
      tmp = value - 1;
      vbits = 0;
      while (tmp > 0) begin
        vbits++;
        tmp = tmp >> 1;
      end
    end
  endfunction
endpackage

package keymgr_reg_pkg;
  parameter int NumSaltReg = 8;
  parameter int NumSwBindingReg = 8;
endpackage

package edn_pkg;
  parameter int ENDPOINT_BUS_WIDTH = 32;
endpackage

package otp_ctrl_pkg;
  typedef struct packed {
    logic valid;
    logic [255:0] key_share0;
    logic [255:0] key_share1;
  } otp_keymgr_key_t;
endpackage

module prim_buf #(
  parameter int Width = 1
) (
  input  logic [Width-1:0] in_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in_i;
endmodule

module prim_flop #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = '0
) (
  input  logic clk_i,
  input  logic rst_ni,
  input  logic [Width-1:0] d_i,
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

module prim_flop_2sync #(
  parameter int Width = 1
) (
  input  logic clk_i,
  input  logic rst_ni,
  input  logic [Width-1:0] d_i,
  output logic [Width-1:0] q_o
);
  logic [Width-1:0] q1;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      q1  <= '0;
      q_o <= '0;
    end else begin
      q1  <= d_i;
      q_o <= q1;
    end
  end
endmodule
EOF

cat > "$TB_DIR/tb.sv" <<'EOF'
module tb;
  import keymgr_pkg::*;
  import otp_ctrl_pkg::*;

  logic clk = 1'b0;
  logic rst_ni = 1'b0;
  always #5 clk = ~clk;

  logic en_i;
  logic regfile_intg_err_i;
  logic shadowed_err_i;
  logic state_intg_err_o;

  logic op_start_i;
  keymgr_ops_e op_i;
  logic [CdiWidth-1:0] op_cdi_sel_i;
  logic op_done_o;
  keymgr_op_status_e status_o;
  logic [ErrLastPos-1:0] error_o;
  logic [FaultLastPos-1:0] fault_o;
  logic data_en_o;
  logic data_valid_o;
  logic wipe_key_o;
  keymgr_working_state_e working_state_o;
  logic sw_binding_unlock_o;
  logic init_o;

  otp_keymgr_key_t root_key_i;
  keymgr_gen_out_e hw_sel_o;
  keymgr_stage_e stage_sel_o;
  logic [CdiWidth-1:0] cdi_sel_o;

  logic adv_en_o;
  logic id_en_o;
  logic gen_en_o;
  hw_key_req_t key_o;
  logic kmac_done_i;
  logic kmac_input_invalid_i;
  logic kmac_fsm_err_i;
  logic kmac_op_err_i;
  logic kmac_cmd_err_i;
  logic [Shares-1:0][KeyWidth-1:0] kmac_data_i;

  logic [Shares-1:0][RandWidth-1:0] entropy_i;
  logic prng_reseed_ack_i;
  logic prng_reseed_req_o;
  logic prng_en_o;
  int cycle_count;

`ifdef FIX_KMAC_PARAM
  keymgr_ctrl #(
    .KmacEnMasking(1'b0)
  ) dut (
`else
  keymgr_ctrl dut (
`endif
    .clk_i(clk),
    .rst_ni,
    .en_i,
    .regfile_intg_err_i,
    .shadowed_err_i,
    .state_intg_err_o,
    .op_start_i,
    .op_i,
    .op_cdi_sel_i,
    .op_done_o,
    .status_o,
    .error_o,
    .fault_o,
    .data_en_o,
    .data_valid_o,
    .wipe_key_o,
    .working_state_o,
    .sw_binding_unlock_o,
    .init_o,
    .root_key_i,
    .hw_sel_o,
    .stage_sel_o,
    .cdi_sel_o,
    .adv_en_o,
    .id_en_o,
    .gen_en_o,
    .key_o,
    .kmac_done_i,
    .kmac_input_invalid_i,
    .kmac_fsm_err_i,
    .kmac_op_err_i,
    .kmac_cmd_err_i,
    .kmac_data_i,
    .entropy_i,
    .prng_reseed_ack_i,
    .prng_reseed_req_o,
    .prng_en_o
  );

  task automatic tick(int count);
    repeat (count) @(posedge clk);
  endtask

  always @(posedge clk) begin
    cycle_count <= cycle_count + 1;
  end

  task automatic wait_for_signal(const ref logic sig, input logic exp, int max_cycles,
                                 string where);
    int cycles;
    for (cycles = 0; cycles < max_cycles; cycles++) begin
      if (sig === exp) return;
      @(posedge clk);
    end
    $fatal(1,
           "Timed out waiting for %s=%0b at cycle %0d (state=%0d status=%0d adv=%0b op_done=%0b prng_req=%0b)",
           where, exp, cycle_count, working_state_o, status_o, adv_en_o, op_done_o,
           prng_reseed_req_o);
  endtask

  task automatic wait_for_state(keymgr_working_state_e exp_state, int max_cycles, string where);
    int cycles;
    for (cycles = 0; cycles < max_cycles; cycles++) begin
      if (working_state_o == exp_state) return;
      @(posedge clk);
    end
    $fatal(1, "Timed out waiting for state %0d at %s, got %0d", exp_state, where,
           working_state_o);
  endtask

  task automatic pulse_kmac_done();
    kmac_done_i = 1'b1;
    @(posedge clk);
    kmac_done_i = 1'b0;
  endtask

  task automatic reset_to_init();
    op_i = OpAdvance;
    op_start_i = 1'b1;
    @(posedge clk);
    op_start_i = 1'b0;

    wait_for_signal(prng_reseed_req_o, 1'b1, 50, "prng_reseed_req_o");
    prng_reseed_ack_i = 1'b1;
    @(posedge clk);
    prng_reseed_ack_i = 1'b0;

    wait_for_state(StInit, 200, "reset_to_init");
  endtask

  task automatic run_advance(
      output keymgr_op_status_e done_status,
      output logic [ErrLastPos-1:0] done_error,
      output keymgr_working_state_e final_state
  );
    op_i = OpAdvance;
    op_start_i = 1'b1;

    wait_for_signal(adv_en_o, 1'b1, 50, "adv_en_o pulse 1");
    pulse_kmac_done();

    wait_for_signal(adv_en_o, 1'b0, 50, "adv_en_o low between pulses");
    wait_for_signal(adv_en_o, 1'b1, 50, "adv_en_o pulse 2");
    pulse_kmac_done();

    wait_for_signal(op_done_o, 1'b1, 50, "op_done_o");
    done_status = status_o;
    done_error = error_o;

    @(posedge clk);
    op_start_i = 1'b0;
    @(posedge clk);
    final_state = working_state_o;
  endtask

  initial begin
    en_i = 1'b1;
    regfile_intg_err_i = 1'b0;
    shadowed_err_i = 1'b0;
    op_start_i = 1'b0;
    op_i = OpAdvance;
    op_cdi_sel_i = '0;
    root_key_i = '0;
    root_key_i.valid = 1'b1;
    root_key_i.key_share0 = 256'h0123;
    root_key_i.key_share1 = 256'h4567;
    kmac_done_i = 1'b0;
    kmac_input_invalid_i = 1'b0;
    kmac_fsm_err_i = 1'b0;
    kmac_op_err_i = 1'b0;
    kmac_cmd_err_i = 1'b0;
    kmac_data_i[0] = 256'h1111;
    kmac_data_i[1] = 256'h2222;
    entropy_i[0] = 32'h13579bdf;
    entropy_i[1] = 32'h2468ace1;
    prng_reseed_ack_i = 1'b0;
    cycle_count = 0;

    tick(4);
    rst_ni = 1'b1;
    tick(4);

    reset_to_init();

    kmac_data_i[0] = 256'hdeadbeef;
    kmac_data_i[1] = '0;

    begin
      keymgr_op_status_e done_status;
      logic [ErrLastPos-1:0] done_error;
      keymgr_working_state_e final_state;
      run_advance(done_status, done_error, final_state);

`ifdef FIX_KMAC_PARAM
      if (done_status != OpDoneSuccess) begin
        $fatal(1, "Expected OpDoneSuccess, got %0d", done_status);
      end
      if (final_state != StCreatorRootKey) begin
        $fatal(1, "Expected StCreatorRootKey, got %0d", final_state);
      end
      $display("FIXED_PATH_PASS");
      $finish(0);
`else
      if (done_status != OpDoneFail) begin
        $fatal(1, "Expected OpDoneFail, got %0d", done_status);
      end
      if (!done_error[ErrInvalidOut]) begin
        $fatal(1, "Expected ErrInvalidOut to be asserted, got %b", done_error);
      end
      if (final_state != StDisabled) begin
        $fatal(1, "Expected StDisabled, got %0d", final_state);
      end
      $display("BUG_REPRODUCED");
      $fatal(1, "Base design disables keymgr when share1 is zero");
`endif
    end
  end
endmodule
EOF

compile_and_run() {
  local build_dir="$1"
  local extra_define="$2"
  local compile_log="$build_dir/compile.log"
  local run_log="$build_dir/run.log"

  rm -rf "$build_dir"
  mkdir -p "$build_dir"

  local vcs_cmd=(
    vcs
    -full64
    -sverilog
    -timescale=1ns/1ps
    +define+SYNTHESIS
    +incdir+/home/opentitan/hw/ip/prim/rtl
  )

  if [[ -n "$extra_define" ]]; then
    vcs_cmd+=("$extra_define")
  fi

  vcs_cmd+=(
    "$TB_DIR/stubs.sv"
    "/home/opentitan/hw/ip/keymgr/rtl/keymgr_pkg.sv"
    "/home/opentitan/hw/ip/keymgr/rtl/keymgr_cnt.sv"
    "/home/opentitan/hw/ip/keymgr/rtl/keymgr_ctrl.sv"
    "$TB_DIR/tb.sv"
    -top
    tb
    -o
    "$build_dir/simv"
  )

  "${vcs_cmd[@]}" >"$compile_log" 2>&1
  local compile_rc=$?
  if [[ $compile_rc -ne 0 ]]; then
    tail -n 60 "$compile_log"
    return 125
  fi

  "$build_dir/simv" >"$run_log" 2>&1
  cat "$run_log"

  if grep -q "FIXED_PATH_PASS" "$run_log"; then
    return 0
  fi
  if grep -q "BUG_REPRODUCED" "$run_log"; then
    return 1
  fi
  return 2
}

rc=0
compile_and_run "$TB_DIR/build_fix_param" "+define+FIX_KMAC_PARAM"
rc=$?
if [[ $rc -ne 0 ]]; then
  compile_and_run "$TB_DIR/build_legacy" ""
  rc=$?
fi

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
