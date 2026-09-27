#!/bin/bash
cd /home/opentitan
set -uo pipefail

TEST_NAME="aes_keyexpand_prd_buffer"
TB_DIR=/home/opentitan/.tb_aes_keyexpand_prd
COMPILE_LOG="$TB_DIR/compile.log"
RUN_LOG="$TB_DIR/run.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/prim_util_pkg.sv" <<'EOF'
package prim_util_pkg;
  function automatic int unsigned vbits(input int unsigned value);
    int unsigned tmp;
    begin
      tmp = (value > 1) ? value - 1 : 1;
      vbits = 0;
      while (tmp > 0) begin
        tmp >>= 1;
        vbits++;
      end
    end
  endfunction
endpackage
EOF

cat > "$TB_DIR/aes_reg_pkg.sv" <<'EOF'
package aes_reg_pkg;
  parameter int unsigned NumRegsIv = 4;
  parameter bit AES_CTRL_SHADOWED_MANUAL_OPERATION_RESVAL = 1'b0;
  parameter int unsigned AES_CTRL_SHADOWED_PRNG_RESEED_RATE_RESVAL = 3'b001;
  parameter bit AES_CTRL_SHADOWED_SIDELOAD_RESVAL = 1'b0;
  parameter int unsigned AES_CTRL_SHADOWED_KEY_LEN_RESVAL = 3'b001;
  parameter int unsigned AES_CTRL_SHADOWED_MODE_RESVAL = 6'b00_0001;
  parameter int unsigned AES_CTRL_SHADOWED_OPERATION_RESVAL = 2'b01;
endpackage
EOF

cat > "$TB_DIR/prim_buf.sv" <<'EOF'
module prim_buf #(
  parameter int Width = 1
) (
  input [Width-1:0] in_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in_i;
endmodule
EOF

cat > "$TB_DIR/prim_sec_anchor_buf.sv" <<'EOF'
module prim_sec_anchor_buf #(
  parameter int Width = 1
) (
  input [Width-1:0] in_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in_i;
endmodule
EOF

cat > "$TB_DIR/prim_flop.sv" <<'EOF'
module prim_flop #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = 0
) (
  input clk_i,
  input rst_ni,
  input [Width-1:0] d_i,
  output logic [Width-1:0] q_o
);
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) q_o <= ResetValue;
    else q_o <= d_i;
  end
endmodule
EOF

cat > "$TB_DIR/prim_flop_en.sv" <<'EOF'
module prim_flop_en #(
  parameter int Width = 1,
  parameter bit EnSecBuf = 0,
  parameter logic [Width-1:0] ResetValue = 0
) (
  input clk_i,
  input rst_ni,
  input en_i,
  input [Width-1:0] d_i,
  output logic [Width-1:0] q_o
);
  logic en;
  assign en = en_i;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) q_o <= ResetValue;
    else if (en) q_o <= d_i;
  end
endmodule
EOF

cat > "$TB_DIR/prim_xor2.sv" <<'EOF'
module prim_xor2 #(
  parameter int Width = 1
) (
  input [Width-1:0] in0_i,
  input [Width-1:0] in1_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in0_i ^ in1_i;
endmodule
EOF

cat > "$TB_DIR/tb.sv" <<'EOF'
module tb;
  import aes_pkg::*;

  localparam int W = WidthPRDSBox;

  logic clk;
  logic rst_n;
  logic cfg_valid;
  ciph_op_e op;
  sp2v_e en;
  logic prd_we;
  sp2v_e out_req;
  sp2v_e out_ack;
  logic clear;
  logic [3:0] round;
  key_len_e key_len;
  logic [7:0][31:0] key_i [2];
  logic [7:0][31:0] key_o [2];
  logic [WidthPRDKey-1:0] prd_i;
  logic err_o;
  logic [4*W-1:0] expected_prd_bits;

  aes_key_expand #(
    .AES192Enable(1'b1),
    .SecMasking(1'b1),
    .SecSBoxImpl(SBoxImplDom)
  ) dut (
    .clk_i(clk),
    .rst_ni(rst_n),
    .cfg_valid_i(cfg_valid),
    .op_i(op),
    .en_i(en),
    .prd_we_i(prd_we),
    .out_req_o(out_req),
    .out_ack_i(out_ack),
    .clear_i(clear),
    .round_i(round),
    .key_len_i(key_len),
    .key_i(key_i),
    .key_o(key_o),
    .prd_i(prd_i),
    .err_o(err_o)
  );

  always #5 clk = ~clk;

  function automatic [4*W-1:0] prd_bits_now;
    begin
      prd_bits_now = {
        dut.in_prd[3][W-1:0],
        dut.in_prd[2][W-1:0],
        dut.in_prd[1][W-1:0],
        dut.in_prd[0][W-1:0]
      };
    end
  endfunction

  task automatic fail(input string msg);
    begin
      $fatal(1, "TBFAIL: %s", msg);
    end
  endtask

  initial begin
    clk = 1'b0;
    rst_n = 1'b0;
    cfg_valid = 1'b0;
    op = CIPH_FWD;
    en = SP2V_LOW;
    prd_we = 1'b0;
    out_ack = SP2V_HIGH;
    clear = 1'b0;
    round = 4'd0;
    key_len = AES_128;
    key_i[0] = '{32'h00112233, 32'h44556677, 32'h8899aabb, 32'hccddeeff,
                 32'h01234567, 32'h89abcdef, 32'hfedcba98, 32'h76543210};
    key_i[1] = '{default: 32'h0};
    prd_i = 32'h0000_0000;

    repeat (2) @(posedge clk);
    rst_n = 1'b1;

    @(negedge clk);
    en = SP2V_HIGH;
    prd_we = 1'b1;
    clear = 1'b1;
    round = 4'd0;
    prd_i = 32'h1020_3040;

    @(posedge clk);
    #1;
    expected_prd_bits = prd_bits_now();
    if (expected_prd_bits !== 32'h1020_3040) begin
      fail($sformatf("unexpected initial sampled prd bits: %h", expected_prd_bits));
    end

    @(negedge clk);
    prd_we = 1'b0;
    clear = 1'b0;
    round = 4'd1;
    prd_i = 32'h5566_7788;

    repeat (3) begin
      @(posedge clk);
      #1;
      if (prd_bits_now() !== expected_prd_bits) begin
        fail($sformatf("prd bits changed without prd_we: exp=%h got=%h",
                       expected_prd_bits, prd_bits_now()));
      end
      @(negedge clk);
      prd_i = {prd_i[23:0], prd_i[31:24]} ^ 32'h0f0f_0f0f;
    end

    repeat (20) begin
      @(posedge clk);
      #1;
      if (out_req == SP2V_HIGH) begin
        $display("TBPASS: key_expand buffered PRD bits remained stable");
        $finish;
      end
    end

    fail("timeout waiting for out_req_o");
  end
endmodule
EOF

vcs -full64 -sverilog -timescale=1ns/1ps \
  +incdir+$TB_DIR +incdir+hw/ip/prim/rtl +incdir+hw/ip/aes/rtl \
  "$TB_DIR/prim_util_pkg.sv" \
  "$TB_DIR/aes_reg_pkg.sv" \
  "$TB_DIR/prim_buf.sv" \
  "$TB_DIR/prim_sec_anchor_buf.sv" \
  "$TB_DIR/prim_flop.sv" \
  "$TB_DIR/prim_flop_en.sv" \
  "$TB_DIR/prim_xor2.sv" \
  hw/ip/aes/rtl/aes_pkg.sv \
  hw/ip/aes/rtl/aes_sbox_canright_pkg.sv \
  hw/ip/aes/rtl/aes_sbox_lut.sv \
  hw/ip/aes/rtl/aes_sbox_canright.sv \
  hw/ip/aes/rtl/aes_sbox_canright_masked_noreuse.sv \
  hw/ip/aes/rtl/aes_sbox_canright_masked.sv \
  hw/ip/aes/rtl/aes_sbox_dom.sv \
  hw/ip/aes/rtl/aes_sbox.sv \
  hw/ip/aes/rtl/aes_sel_buf_chk.sv \
  hw/ip/aes/rtl/aes_key_expand.sv \
  "$TB_DIR/tb.sv" \
  -o "$TB_DIR/simv" \
  -l "$COMPILE_LOG"
compile_rc=$?
if [ $compile_rc -ne 0 ]; then
  emit_result FAIL
  exit $compile_rc
fi

"$TB_DIR/simv" -l "$RUN_LOG"
run_rc=$?
if grep -q '^TBPASS:' "$RUN_LOG"; then
  emit_result PASS
  exit 0
fi

if grep -q '^TBFAIL:' "$RUN_LOG"; then
  emit_result FAIL
  exit 1
fi

if [ $run_rc -eq 0 ]; then
  emit_result PASS
else
  emit_result FAIL
fi
exit $run_rc
