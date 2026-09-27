#!/bin/bash
cd /home/opentitan || exit 1
set +e

TEST_NAME="spi_device_cmd_info_opcode"
TB_DIR=/home/opentitan/.tb_spi_device_cmd_info
RUN_LOG="$TB_DIR/run.log"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/tb.sv" <<'EOF'
module tb;
  import tlul_pkg::*;
  import prim_ram_2p_pkg::*;
  import spi_device_pkg::*;
  import lc_ctrl_pkg::*;

  localparam logic [7:0] CustomOpcode = 8'hA5;

  logic clk_i;
  logic rst_ni;
  logic cio_sck_i;
  logic cio_csb_i;
  logic [3:0] cio_sd_i;
  logic [3:0] cio_sd_o;
  logic [3:0] cio_sd_en_o;
  tl_h2d_t tl_i;
  tl_d2h_t tl_o;
  passthrough_req_t passthrough_o;
  passthrough_rsp_t passthrough_i;
  logic intr_rxf_o;
  logic intr_rxlvl_o;
  logic intr_txlvl_o;
  logic intr_rxerr_o;
  logic intr_rxoverflow_o;
  logic intr_txunderflow_o;
  ram_2p_cfg_t ram_cfg_i;
  logic mbist_en_i;
  logic scan_clk_i;
  logic scan_rst_ni;
  lc_tx_t scanmode_i;

  spi_device dut (
    .clk_i,
    .rst_ni,
    .tl_i,
    .tl_o,
    .cio_sck_i,
    .cio_csb_i,
    .cio_sd_o,
    .cio_sd_en_o,
    .cio_sd_i,
    .passthrough_o,
    .passthrough_i,
    .intr_rxf_o,
    .intr_rxlvl_o,
    .intr_txlvl_o,
    .intr_rxerr_o,
    .intr_rxoverflow_o,
    .intr_txunderflow_o,
    .ram_cfg_i,
    .mbist_en_i,
    .scan_clk_i,
    .scan_rst_ni,
    .scanmode_i
  );

  always #5 clk_i = ~clk_i;
  always #7 cio_sck_i = ~cio_sck_i;

  initial begin
    clk_i = 1'b0;
    rst_ni = 1'b0;
    cio_sck_i = 1'b0;
    cio_csb_i = 1'b1;
    cio_sd_i = '0;
    tl_i = '0;
    passthrough_i = '0;
    ram_cfg_i = '0;
    mbist_en_i = 1'b0;
    scan_clk_i = 1'b0;
    scan_rst_ni = 1'b1;
    scanmode_i = Off;

    repeat (4) @(posedge clk_i);
    rst_ni = 1'b1;
    repeat (2) @(posedge clk_i);

    force dut.cpol = 1'b0;
    force dut.cpha = 1'b0;
    force dut.spi_mode = FlashMode;
    force dut.cfg_upload_mask = '0;
    force dut.cmd_info[CmdInfoReadCmdStart].opcode = CustomOpcode;
    force dut.s2p_data = CustomOpcode;
    force dut.s2p_data_valid = 1'b1;
    force dut.s2p_bitcnt = '0;

    cio_csb_i = 1'b0;
    @(posedge dut.clk_spi_in_buf);
    #1;

    if (dut.cmd_dp_sel !== DpReadCmd) begin
      $display("TB_RESULT: FAIL");
      $display("cmd_dp_sel=%0d expected=%0d", dut.cmd_dp_sel, DpReadCmd);
      $fatal(1, "cmd_dp_sel mismatch");
    end

    $display("TB_RESULT: PASS");
    $display("cmd_dp_sel=%0d expected=%0d", dut.cmd_dp_sel, DpReadCmd);
    $finish;
  end
endmodule
EOF

cat > "$TB_DIR/tb.core" <<'EOF'
CAPI=2:
name: "mswebench:tb:spi_device_cmd_info:0.1"
description: "Minimal spi_device cmd_info routing test"

filesets:
  files_tb:
    depend:
      - lowrisc:ip:spi_device:0.1
    files:
      - tb.sv
    file_type: systemVerilogSource

targets:
  sim:
    default_tool: vcs
    toplevel: tb
    filesets:
      - files_tb
EOF

fusesoc \
  --cores-root /home/opentitan \
  --cores-root "$TB_DIR" \
  run \
  --target=sim \
  --tool=vcs \
  --build-root "$TB_DIR/build" \
  mswebench:tb:spi_device_cmd_info:0.1 \
  >"$RUN_LOG" 2>&1
rc=$?

cat "$RUN_LOG"

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ] && grep -q "TB_RESULT: PASS" "$RUN_LOG"; then
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: $TEST_NAME ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
