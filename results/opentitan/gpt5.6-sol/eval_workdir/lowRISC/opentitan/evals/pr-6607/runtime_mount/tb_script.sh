#!/bin/bash
cd /home/opentitan || exit 1

TB_DIR=/home/opentitan/.tb_otp_kdi_reqack
rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/prim_assert.sv" <<'EOF'
`ifndef PRIM_ASSERT_SV_
`define PRIM_ASSERT_SV_
`define ASSERT_INIT(__name, __expr)
`define ASSERT_KNOWN(__name, __sig)
`endif
EOF

cat > "$TB_DIR/lc_ctrl_pkg.sv" <<'EOF'
package lc_ctrl_pkg;
  parameter int TxWidth = 4;
  typedef enum logic [TxWidth-1:0] {
    On = 4'b1010,
    Off = 4'b0101
  } lc_tx_e;
  typedef logic [TxWidth-1:0] lc_tx_t;
endpackage
EOF

cat > "$TB_DIR/otp_ctrl_reg_pkg.sv" <<'EOF'
package otp_ctrl_reg_pkg;
endpackage
EOF

cat > "$TB_DIR/otp_ctrl_part_pkg.sv" <<'EOF'
package otp_ctrl_part_pkg;
  typedef enum logic [0:0] {
    StandardMode = 1'b0
  } digest_mode_e;
endpackage
EOF

cat > "$TB_DIR/prim_util_pkg.sv" <<'EOF'
package prim_util_pkg;
  function automatic int vbits(input int value);
    if (value <= 1) begin
      return 1;
    end
    return $clog2(value);
  endfunction
endpackage
EOF

cat > "$TB_DIR/otp_ctrl_pkg.sv" <<'EOF'
package otp_ctrl_pkg;
  parameter int FlashKeySeedWidth = 256;
  parameter int SramKeySeedWidth = 128;
  parameter int FlashKeyWidth = 128;
  parameter int SramKeyWidth = 128;
  parameter int SramNonceWidth = 128;
  parameter int OtbnKeyWidth = 128;
  parameter int OtbnNonceWidth = 256;
  parameter int EdnDataWidth = 64;
  parameter int ConstSelWidth = 2;
  parameter int ScrmblBlockWidth = 64;
  parameter int ScrmblKeyWidth = 128;
  parameter int NumSramKeyReqSlots = 1;

  typedef enum logic [2:0] {
    Decrypt,
    Encrypt,
    LoadShadow,
    Digest,
    DigestInit,
    DigestFinalize
  } otp_scrmbl_cmd_e;

  typedef enum logic [1:0] {
    FlashDataKey,
    FlashAddrKey,
    SramDataKey
  } digest_sel_e;

  typedef struct packed {
    logic data_req;
    logic addr_req;
  } flash_otp_key_req_t;

  typedef struct packed {
    logic data_ack;
    logic addr_ack;
    logic [FlashKeyWidth-1:0] key;
    logic [FlashKeyWidth-1:0] rand_key;
    logic seed_valid;
  } flash_otp_key_rsp_t;

  typedef struct packed {
    logic req;
  } sram_otp_key_req_t;

  typedef struct packed {
    logic ack;
    logic [SramKeyWidth-1:0] key;
    logic [SramNonceWidth-1:0] nonce;
    logic seed_valid;
  } sram_otp_key_rsp_t;

  typedef struct packed {
    logic req;
  } otbn_otp_key_req_t;

  typedef struct packed {
    logic ack;
    logic [OtbnKeyWidth-1:0] key;
    logic [OtbnNonceWidth-1:0] nonce;
    logic seed_valid;
  } otbn_otp_key_rsp_t;
endpackage
EOF

cat > "$TB_DIR/prim_flop.sv" <<'EOF'
module prim_flop #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = '0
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

cat > "$TB_DIR/prim_arbiter_tree.sv" <<'EOF'
module prim_arbiter_tree #(
  parameter int N = 1,
  parameter int DW = 1,
  parameter bit EnDataPort = 1,
  parameter bit EnReqStabA = 1,
  localparam int IdxW = (N <= 1) ? 1 : $clog2(N)
) (
  input                    clk_i,
  input                    rst_ni,
  input        [N-1:0]     req_i,
  input        [DW-1:0]    data_i [N],
  output logic [N-1:0]     gnt_o,
  output logic [IdxW-1:0]  idx_o,
  output logic             valid_o,
  output logic [DW-1:0]    data_o,
  input                    ready_i
);
  integer i;
  logic unused_inputs;

  assign unused_inputs = ^{clk_i, rst_ni, EnDataPort, EnReqStabA};

  always_comb begin
    gnt_o = '0;
    idx_o = '0;
    valid_o = 1'b0;
    data_o = '0;

    for (i = 0; i < N; i++) begin
      if (!valid_o && req_i[i]) begin
        valid_o = 1'b1;
        idx_o = IdxW'(i);
        data_o = data_i[i];
        if (ready_i) begin
          gnt_o[i] = 1'b1;
        end
      end
    end
  end
endmodule
EOF

cat > "$TB_DIR/tb.sv" <<'EOF'
module tb;
  import lc_ctrl_pkg::*;
  import otp_ctrl_pkg::*;
  import otp_ctrl_reg_pkg::*;
  import otp_ctrl_part_pkg::*;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;
  logic kdi_en_i = 1'b1;
  lc_tx_t escalate_en_i;
  logic fsm_err_o;
  logic scrmbl_key_seed_valid_i;
  logic [FlashKeySeedWidth-1:0] flash_data_key_seed_i;
  logic [FlashKeySeedWidth-1:0] flash_addr_key_seed_i;
  logic [SramKeySeedWidth-1:0] sram_data_key_seed_i;
  logic edn_req_o;
  logic edn_ack_i;
  logic [EdnDataWidth-1:0] edn_data_i;
  flash_otp_key_req_t flash_otp_key_i;
  flash_otp_key_rsp_t flash_otp_key_o;
  sram_otp_key_req_t [NumSramKeyReqSlots-1:0] sram_otp_key_i;
  sram_otp_key_rsp_t [NumSramKeyReqSlots-1:0] sram_otp_key_o;
  otbn_otp_key_req_t otbn_otp_key_i;
  otbn_otp_key_rsp_t otbn_otp_key_o;
  logic scrmbl_mtx_req_o;
  logic scrmbl_mtx_gnt_i;
  otp_scrmbl_cmd_e scrmbl_cmd_o;
  digest_mode_e scrmbl_mode_o;
  logic [ConstSelWidth-1:0] scrmbl_sel_o;
  logic [ScrmblBlockWidth-1:0] scrmbl_data_o;
  logic scrmbl_valid_o;
  logic scrmbl_ready_i;
  logic scrmbl_valid_i;
  logic [ScrmblBlockWidth-1:0] scrmbl_data_i;
  logic edn_req_seen_q;
  logic ack_observed_q;

  always #5 clk_i = ~clk_i;

  otp_ctrl_kdi dut (
    .clk_i,
    .rst_ni,
    .kdi_en_i,
    .escalate_en_i,
    .fsm_err_o,
    .scrmbl_key_seed_valid_i,
    .flash_data_key_seed_i,
    .flash_addr_key_seed_i,
    .sram_data_key_seed_i,
    .edn_req_o,
    .edn_ack_i,
    .edn_data_i,
    .flash_otp_key_i,
    .flash_otp_key_o,
    .sram_otp_key_i,
    .sram_otp_key_o,
    .otbn_otp_key_i,
    .otbn_otp_key_o,
    .scrmbl_mtx_req_o,
    .scrmbl_mtx_gnt_i,
    .scrmbl_cmd_o,
    .scrmbl_mode_o,
    .scrmbl_sel_o,
    .scrmbl_data_o,
    .scrmbl_valid_o,
    .scrmbl_ready_i,
    .scrmbl_valid_i,
    .scrmbl_data_i
  );

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      edn_req_seen_q <= 1'b0;
      ack_observed_q <= 1'b0;
    end else begin
      if (edn_req_o) begin
        edn_req_seen_q <= 1'b1;
      end
      if (edn_ack_i) begin
        ack_observed_q <= 1'b1;
      end
    end
  end

  always_ff @(posedge clk_i) begin
    if (rst_ni && edn_ack_i && !edn_req_o) begin
      $error("Observed EDN ACK without EDN REQ");
      $fatal(1);
    end
  end

  initial begin
    escalate_en_i = Off;
    scrmbl_key_seed_valid_i = 1'b1;
    flash_data_key_seed_i = 256'h1;
    flash_addr_key_seed_i = 256'h2;
    sram_data_key_seed_i = 128'h3;
    edn_data_i = 64'h0123_4567_89ab_cdef;
    flash_otp_key_i = '0;
    sram_otp_key_i = '{default: '0};
    otbn_otp_key_i = '0;
    scrmbl_mtx_gnt_i = 1'b1;
    scrmbl_ready_i = 1'b1;
    scrmbl_valid_i = 1'b1;
    scrmbl_data_i = 64'hdeaf_beef_feed_cafe;
    edn_ack_i = 1'b0;

    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;
    flash_otp_key_i.data_req = 1'b1;

    @(posedge edn_req_o);
    @(negedge clk_i);
    escalate_en_i = On;
    @(negedge clk_i);
    edn_ack_i = 1'b1;
    @(negedge clk_i);
    edn_ack_i = 1'b0;

    wait (fsm_err_o === 1'b1);
    wait (ack_observed_q === 1'b1);
    @(posedge clk_i);

    if (!edn_req_seen_q) begin
      $error("EDN request was never observed");
      $fatal(1);
    end

    $display("Observed delayed EDN ACK while REQ stayed asserted across escalation");
    $finish(0);
  end

  initial begin
    repeat (40) @(posedge clk_i);
    $error("Timed out waiting for EDN req/ack scenario");
    $fatal(1);
  end
endmodule
EOF

set +e
vcs -full64 -sverilog -timescale=1ns/1ps \
  +incdir+"$TB_DIR" \
  "$TB_DIR/lc_ctrl_pkg.sv" \
  "$TB_DIR/otp_ctrl_reg_pkg.sv" \
  "$TB_DIR/otp_ctrl_part_pkg.sv" \
  "$TB_DIR/prim_util_pkg.sv" \
  "$TB_DIR/otp_ctrl_pkg.sv" \
  "$TB_DIR/prim_flop.sv" \
  "$TB_DIR/prim_arbiter_tree.sv" \
  /home/opentitan/hw/ip/otp_ctrl/rtl/otp_ctrl_kdi.sv \
  "$TB_DIR/tb.sv" \
  -l "$TB_DIR/compile.log" \
  -o "$TB_DIR/simv"
compile_rc=$?

if [ "$compile_rc" -eq 0 ]; then
  "$TB_DIR/simv" -l "$TB_DIR/run.log"
  sim_rc=$?
  if [ "$sim_rc" -ne 0 ]; then
    rc=$sim_rc
  elif grep -Eq "Observed EDN ACK without EDN REQ|Fatal:|Timed out waiting for EDN req/ack scenario" "$TB_DIR/run.log"; then
    rc=1
  else
    rc=0
  fi
else
  rc=$compile_rc
fi

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: otp_ctrl_kdi_edn_reqack_after_error ... PASS"
else
  echo "TEST: otp_ctrl_kdi_edn_reqack_after_error ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
