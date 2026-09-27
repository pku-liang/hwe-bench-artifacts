#!/bin/bash
set -euo pipefail

cd /home/opentitan
source /etc/opentitan_tools_path.sh >/dev/null 2>&1 || true

TEST_NAME="spi_tpm_invalid_locality"
TEST_STATUS="FAIL"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
COMPILE_LOG="${TB_DIR}/compile.log"
RUN_LOG="${TB_DIR}/run.log"
SIMV="${TB_DIR}/simv"

report_result() {
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${TEST_STATUS}"
  echo "HWE_BENCH_RESULTS_END"
}
trap report_result EXIT

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/prim_assert.sv" <<'EOF'
`ifndef PRIM_ASSERT_SV
`define PRIM_ASSERT_SV
`define ASSERT(__name, __prop, __clk, __rst)
`define ASSERT_INIT(__name, __prop)
`define ASSERT_KNOWN(__name, __sig, __clk, __rst)
`endif
EOF

cat > "${TB_DIR}/lc_ctrl_pkg.sv" <<'EOF'
package lc_ctrl_pkg;
  typedef enum logic [0:0] {
    Off = 1'b0,
    On  = 1'b1
  } lc_tx_t;
endpackage
EOF

cat > "${TB_DIR}/spi_device_pkg.sv" <<'EOF'
package spi_device_pkg;
  typedef logic [7:0] spi_byte_t;
  typedef struct packed {
    logic [7:0] rev;
    logic       locality;
    logic [2:0] max_xfer_size;
  } tpm_cap_t;
endpackage
EOF

cat > "${TB_DIR}/prim_clock_mux2.sv" <<'EOF'
module prim_clock_mux2 #(
  parameter bit NoFpgaBufG = 1'b0
) (
  input  logic clk0_i,
  input  logic clk1_i,
  input  logic sel_i,
  output logic clk_o
);
  assign clk_o = sel_i ? clk1_i : clk0_i;
endmodule
EOF

cat > "${TB_DIR}/prim_edge_detector.sv" <<'EOF'
module prim_edge_detector #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = '0,
  parameter bit EnSync = 1'b0
) (
  input  logic             clk_i,
  input  logic             rst_ni,
  input  logic [Width-1:0] d_i,
  output logic [Width-1:0] q_sync_o,
  output logic [Width-1:0] q_posedge_pulse_o,
  output logic [Width-1:0] q_negedge_pulse_o
);
  logic [Width-1:0] q_prev;
  logic [Width-1:0] q_curr;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      q_prev <= ResetValue;
      q_curr <= ResetValue;
    end else begin
      q_prev <= q_curr;
      q_curr <= d_i;
    end
  end

  assign q_sync_o = q_curr;
  assign q_posedge_pulse_o = ~q_prev & q_curr;
  assign q_negedge_pulse_o = q_prev & ~q_curr;
endmodule
EOF

cat > "${TB_DIR}/prim_fifo_async.sv" <<'EOF'
module prim_fifo_async #(
  parameter int Width = 1,
  parameter int Depth = 4,
  parameter bit OutputZeroIfEmpty = 1'b0,
  localparam int PtrW = $clog2(Depth + 1)
) (
  input  logic              clk_wr_i,
  input  logic              rst_wr_ni,
  input  logic              wvalid_i,
  output logic              wready_o,
  input  logic [Width-1:0]  wdata_i,
  output logic [PtrW-1:0]   wdepth_o,
  input  logic              clk_rd_i,
  input  logic              rst_rd_ni,
  output logic              rvalid_o,
  input  logic              rready_i,
  output logic [Width-1:0]  rdata_o,
  output logic [PtrW-1:0]   rdepth_o
);
  logic [Width-1:0] last_wdata_q;

  always_ff @(posedge clk_wr_i or negedge rst_wr_ni) begin
    if (!rst_wr_ni) begin
      last_wdata_q <= '0;
    end else if (wvalid_i) begin
      last_wdata_q <= wdata_i;
    end
  end

  assign wready_o = 1'b1;
  assign wdepth_o = '0;
  assign rvalid_o = 1'b0;
  assign rdepth_o = '0;
  assign rdata_o = OutputZeroIfEmpty ? '0 : last_wdata_q;
endmodule
EOF

cat > "${TB_DIR}/prim_slicer.sv" <<'EOF'
module prim_slicer #(
  parameter int InW = 32,
  parameter int OutW = 8,
  parameter int IndexW = 2
) (
  input  logic [IndexW-1:0] sel_i,
  input  logic [InW-1:0]    data_i,
  output logic [OutW-1:0]   data_o
);
  always_comb begin
    data_o = data_i[sel_i * OutW +: OutW];
  end
endmodule
EOF

cat > "${TB_DIR}/tb.sv" <<'EOF'
`timescale 1ns/1ps

module tb;
  import lc_ctrl_pkg::*;

  localparam logic [31:0] InvalidAccessReadCmd = 32'h83D45000;

  logic clk_in_i;
  logic clk_out_i;
  logic sys_clk_i;
  logic sys_rst_ni;
  logic scan_rst_ni;
  lc_tx_t scanmode_i;
  logic csb_i;
  logic mosi_i;
  logic miso_o;
  logic miso_en_o;
  spi_device_pkg::tpm_cap_t tpm_cap_o;
  logic cfg_tpm_en_i;
  logic cfg_tpm_mode_i;
  logic cfg_tpm_hw_reg_dis_i;
  logic cfg_tpm_reg_chk_dis_i;
  logic cfg_tpm_invalid_locality_i;
  logic [39:0] sys_access_reg_i;
  logic [31:0] sys_int_enable_reg_i;
  logic [7:0] sys_int_vector_reg_i;
  logic [31:0] sys_int_status_reg_i;
  logic [31:0] sys_intf_capability_reg_i;
  logic [31:0] sys_status_reg_i;
  logic [31:0] sys_id_reg_i;
  logic [7:0] sys_rid_reg_i;
  logic sys_cmdaddr_rvalid_o;
  logic [31:0] sys_cmdaddr_rdata_o;
  logic sys_cmdaddr_rready_i;
  logic sys_wrfifo_rvalid_o;
  logic [7:0] sys_wrfifo_rdata_o;
  logic sys_wrfifo_rready_i;
  logic sys_rdfifo_wvalid_i;
  logic [7:0] sys_rdfifo_wdata_i;
  logic sys_rdfifo_wready_o;
  logic sys_cmdaddr_notempty_o;
  logic sys_rdfifo_notempty_o;
  logic [2:0] sys_rdfifo_depth_o;
  logic [2:0] sys_wrfifo_depth_o;

  logic [7:0] response_bytes [0:4];
  integer idx;

  spi_tpm dut (
    .clk_in_i(clk_in_i),
    .clk_out_i(clk_out_i),
    .sys_clk_i(sys_clk_i),
    .sys_rst_ni(sys_rst_ni),
    .scan_rst_ni(scan_rst_ni),
    .scanmode_i(scanmode_i),
    .csb_i(csb_i),
    .mosi_i(mosi_i),
    .miso_o(miso_o),
    .miso_en_o(miso_en_o),
    .tpm_cap_o(tpm_cap_o),
    .cfg_tpm_en_i(cfg_tpm_en_i),
    .cfg_tpm_mode_i(cfg_tpm_mode_i),
    .cfg_tpm_hw_reg_dis_i(cfg_tpm_hw_reg_dis_i),
    .cfg_tpm_reg_chk_dis_i(cfg_tpm_reg_chk_dis_i),
    .cfg_tpm_invalid_locality_i(cfg_tpm_invalid_locality_i),
    .sys_access_reg_i(sys_access_reg_i),
    .sys_int_enable_reg_i(sys_int_enable_reg_i),
    .sys_int_vector_reg_i(sys_int_vector_reg_i),
    .sys_int_status_reg_i(sys_int_status_reg_i),
    .sys_intf_capability_reg_i(sys_intf_capability_reg_i),
    .sys_status_reg_i(sys_status_reg_i),
    .sys_id_reg_i(sys_id_reg_i),
    .sys_rid_reg_i(sys_rid_reg_i),
    .sys_cmdaddr_rvalid_o(sys_cmdaddr_rvalid_o),
    .sys_cmdaddr_rdata_o(sys_cmdaddr_rdata_o),
    .sys_cmdaddr_rready_i(sys_cmdaddr_rready_i),
    .sys_wrfifo_rvalid_o(sys_wrfifo_rvalid_o),
    .sys_wrfifo_rdata_o(sys_wrfifo_rdata_o),
    .sys_wrfifo_rready_i(sys_wrfifo_rready_i),
    .sys_rdfifo_wvalid_i(sys_rdfifo_wvalid_i),
    .sys_rdfifo_wdata_i(sys_rdfifo_wdata_i),
    .sys_rdfifo_wready_o(sys_rdfifo_wready_o),
    .sys_cmdaddr_notempty_o(sys_cmdaddr_notempty_o),
    .sys_rdfifo_notempty_o(sys_rdfifo_notempty_o),
    .sys_rdfifo_depth_o(sys_rdfifo_depth_o),
    .sys_wrfifo_depth_o(sys_wrfifo_depth_o)
  );

  initial begin
    clk_in_i = 1'b0;
    forever #5 clk_in_i = ~clk_in_i;
  end

  initial begin
    clk_out_i = 1'b1;
    forever #5 clk_out_i = ~clk_out_i;
  end

  initial begin
    sys_clk_i = 1'b0;
    forever #7 sys_clk_i = ~sys_clk_i;
  end

  task automatic xfer_byte(input logic [7:0] tx_byte, output logic [7:0] rx_byte);
    int bit_idx;
    begin
      for (bit_idx = 7; bit_idx >= 0; bit_idx--) begin
        mosi_i = tx_byte[bit_idx];
        @(posedge clk_in_i);
        #1;
        @(posedge clk_out_i);
        #1;
        rx_byte[bit_idx] = miso_o;
      end
    end
  endtask

  task automatic xfer_word(input logic [31:0] tx_word);
    logic [7:0] unused_rx;
    begin
      xfer_byte(tx_word[31:24], unused_rx);
      xfer_byte(tx_word[23:16], unused_rx);
      xfer_byte(tx_word[15:8], unused_rx);
      xfer_byte(tx_word[7:0], unused_rx);
    end
  endtask

  initial begin
    sys_rst_ni = 1'b0;
    scan_rst_ni = 1'b1;
    scanmode_i = Off;
    csb_i = 1'b1;
    mosi_i = 1'b0;
    cfg_tpm_en_i = 1'b1;
    cfg_tpm_mode_i = 1'b0;
    cfg_tpm_hw_reg_dis_i = 1'b0;
    cfg_tpm_reg_chk_dis_i = 1'b0;
    cfg_tpm_invalid_locality_i = 1'b1;
    sys_access_reg_i = 40'h0000000020;
    sys_int_enable_reg_i = '0;
    sys_int_vector_reg_i = '0;
    sys_int_status_reg_i = '0;
    sys_intf_capability_reg_i = '0;
    sys_status_reg_i = '0;
    sys_id_reg_i = 32'hA5A5_5A5A;
    sys_rid_reg_i = 8'h42;
    sys_cmdaddr_rready_i = 1'b0;
    sys_wrfifo_rready_i = 1'b0;
    sys_rdfifo_wvalid_i = 1'b0;
    sys_rdfifo_wdata_i = '0;

    repeat (4) @(posedge clk_in_i);
    sys_rst_ni = 1'b1;
    repeat (4) @(posedge clk_in_i);

    csb_i = 1'b0;
    #1;
    xfer_word(InvalidAccessReadCmd);
    for (idx = 0; idx < 5; idx++) begin
      xfer_byte(8'hA5, response_bytes[idx]);
    end
    csb_i = 1'b1;
    repeat (2) @(posedge clk_in_i);

    $display("TRACE rsp=%02x %02x %02x %02x %02x",
             response_bytes[0], response_bytes[1], response_bytes[2],
             response_bytes[3], response_bytes[4]);

    for (idx = 1; idx < 5; idx++) begin
      if (response_bytes[idx] !== 8'hFF) begin
        $error("Expected invalid locality to return 0xFF, byte[%0d]=0x%02x",
               idx, response_bytes[idx]);
        $fatal(1);
      end
    end

    $display("TRACE invalid locality read returned 0xFF bytes as expected");
    $finish;
  end

  initial begin
    #5000;
    $error("Timeout waiting for invalid locality response");
    $fatal(1);
  end
endmodule
EOF

cat > "${TB_DIR}/files.f" <<EOF
${TB_DIR}/prim_assert.sv
${TB_DIR}/lc_ctrl_pkg.sv
${TB_DIR}/spi_device_pkg.sv
${TB_DIR}/prim_clock_mux2.sv
${TB_DIR}/prim_edge_detector.sv
${TB_DIR}/prim_fifo_async.sv
${TB_DIR}/prim_slicer.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_tpm.sv
${TB_DIR}/tb.sv
EOF

set +e
vcs -full64 -sverilog -timescale=1ns/1ps -f "${TB_DIR}/files.f" -o "${SIMV}" -l "${COMPILE_LOG}"
compile_rc=$?
if [ "${compile_rc}" -eq 0 ]; then
  timeout 45s "${SIMV}" -l "${RUN_LOG}"
  run_rc=$?
else
  run_rc=${compile_rc}
fi
set -e

if [ "${run_rc}" -eq 0 ] && grep -q "TRACE invalid locality read returned 0xFF bytes as expected" "${RUN_LOG}"; then
  TEST_STATUS="PASS"
else
  run_rc=1
fi

exit "${run_rc}"
