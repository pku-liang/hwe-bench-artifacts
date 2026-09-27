#!/bin/bash
cd /home/opentitan
set -euo pipefail

TEST_NAME="rv_dm_lc_sba_gating"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
LOG_DIR="${TB_DIR}/logs"

rm -rf "$TB_DIR"
mkdir -p "$LOG_DIR"

cat > "${TB_DIR}/rv_dm_lc_tb.core" <<'CORE'
CAPI=2:
name: "tbgen:dv:rv_dm_lc_tb:0.1"
description: "Minimal rv_dm lifecycle gating reproducer"
filesets:
  files_dv:
    depend:
      - lowrisc:ip:rv_dm:0.1
    files:
      - tb.sv
    file_type: systemVerilogSource
targets:
  sim:
    toplevel: tb
    filesets:
      - files_dv
    default_tool: vcs
CORE

cat > "${TB_DIR}/tb.sv" <<'SV'
module tb;
  import jtag_pkg::*;
  import tlul_pkg::*;
  import lc_ctrl_pkg::*;
  import prim_alert_pkg::*;
  import rv_dm_reg_pkg::*;

  logic clk_i;
  logic rst_ni;
  lc_ctrl_pkg::lc_tx_t lc_hw_debug_en_i;
  lc_ctrl_pkg::lc_tx_t scanmode_i;
  logic scan_rst_ni;
  logic ndmreset_req_o;
  logic dmactive_o;
  logic [NrHarts-1:0] debug_req_o;
  logic [NrHarts-1:0] unavailable_i;
  tlul_pkg::tl_h2d_t regs_tl_d_i;
  tlul_pkg::tl_d2h_t regs_tl_d_o;
  tlul_pkg::tl_h2d_t rom_tl_d_i;
  tlul_pkg::tl_d2h_t rom_tl_d_o;
  tlul_pkg::tl_h2d_t sba_tl_h_o;
  tlul_pkg::tl_d2h_t sba_tl_h_i;
  prim_alert_pkg::alert_rx_t [NumAlerts-1:0] alert_rx_i;
  prim_alert_pkg::alert_tx_t [NumAlerts-1:0] alert_tx_o;
  jtag_pkg::jtag_req_t jtag_i;
  jtag_pkg::jtag_rsp_t jtag_o;

  bit saw_sba_valid;

  rv_dm dut (
    .clk_i,
    .rst_ni,
    .lc_hw_debug_en_i,
    .scanmode_i,
    .scan_rst_ni,
    .ndmreset_req_o,
    .dmactive_o,
    .debug_req_o,
    .unavailable_i,
    .regs_tl_d_i,
    .regs_tl_d_o,
    .rom_tl_d_i,
    .rom_tl_d_o,
    .sba_tl_h_o,
    .sba_tl_h_i,
    .alert_rx_i,
    .alert_tx_o,
    .jtag_i,
    .jtag_o
  );

  initial begin
    clk_i = 1'b0;
    forever #5 clk_i = ~clk_i;
  end

  initial begin
    jtag_i.tck = 1'b0;
    forever #2 jtag_i.tck = ~jtag_i.tck;
  end

  always @(posedge clk_i) begin
    if (!rst_ni) saw_sba_valid <= 1'b0;
    else if (sba_tl_h_o.a_valid) saw_sba_valid <= 1'b1;
  end

  initial begin
    regs_tl_d_i = tlul_pkg::TL_H2D_DEFAULT;
    rom_tl_d_i = tlul_pkg::TL_H2D_DEFAULT;
    sba_tl_h_i = tlul_pkg::TL_D2H_DEFAULT;
    alert_rx_i = '{default: prim_alert_pkg::ALERT_RX_DEFAULT};
    unavailable_i = '0;
    lc_hw_debug_en_i = lc_ctrl_pkg::Off;
    scanmode_i = lc_ctrl_pkg::Off;
    scan_rst_ni = 1'b1;
    rst_ni = 1'b0;
    jtag_i.trst_n = 1'b0;
    jtag_i.tms = 1'b1;
    jtag_i.tdi = 1'b0;

    repeat (10) @(posedge clk_i);
    rst_ni = 1'b1;
    repeat (10) @(posedge clk_i);
    jtag_i.trst_n = 1'b1;
    repeat (10) @(negedge jtag_i.tck);

    jtag_dmi_wr(7'h10, 32'h00000001);
    jtag_dmi_wr(7'h38, 32'h00047000);
    jtag_dmi_wr(7'h39, 32'h00000040);
    jtag_dmi_wr(7'h3c, 32'h12345678);
    jtag_dmi_wr(7'h38, 32'h00147000);
    jtag_dmi_wr(7'h39, 32'h00000040);
    jtag_dmi_rd(7'h3c);
    jtag_dmi_rd(7'h3c);

    repeat (100) @(posedge clk_i);

    if (saw_sba_valid) begin
      $display("Observed unauthorized SBA request while lc_hw_debug_en_i=Off");
      $fatal(1);
    end

    $display("No SBA request observed while lc_hw_debug_en_i=Off");
    $finish;
  end

  task automatic jtag_dmi_wr(input bit [6:0] addr, input bit [31:0] data);
    bit [63:0] dout;
    jtag_shift(5, 5'h11, 41, {addr, data, 2'h2}, dout);
  endtask

  task automatic jtag_dmi_rd(input bit [6:0] addr);
    bit [63:0] dout;
    jtag_shift(5, 5'h11, 41, {addr, 32'h0, 2'h1}, dout);
    jtag_shift(5, 5'h11, 41, {addr, 32'h0, 2'h0}, dout);
  endtask

  task automatic jtag_shift(
    input int alen,
    input bit [4:0] addr,
    input int dlen,
    input bit [63:0] din,
    output bit [63:0] dout
  );
    jtag_shift_ir(alen, addr);
    jtag_shift_dr(dlen, din, dout);
  endtask

  task automatic jtag_shift_ir(input int alen, input bit [4:0] addr);
    jtag_i.tms = 1'b1;
    jtag_i.tdi = 1'b0;
    @(negedge jtag_i.tck);
    jtag_i.tms = 1'b1;
    @(negedge jtag_i.tck);
    jtag_i.tms = 1'b0;
    @(negedge jtag_i.tck);
    jtag_i.tms = 1'b0;
    @(negedge jtag_i.tck);
    for (int i = 0; i < alen; i++) begin
      jtag_i.tms = (i == alen - 1);
      jtag_i.tdi = addr[i];
      @(negedge jtag_i.tck);
    end
    jtag_i.tms = 1'b1;
    jtag_i.tdi = 1'b0;
    @(negedge jtag_i.tck);
    jtag_i.tms = 1'b0;
    @(negedge jtag_i.tck);
  endtask

  task automatic jtag_shift_dr(input int dlen, input bit [63:0] data, output bit [63:0] dout);
    jtag_i.tms = 1'b1;
    jtag_i.tdi = 1'b0;
    @(negedge jtag_i.tck);
    jtag_i.tms = 1'b0;
    @(negedge jtag_i.tck);
    jtag_i.tms = 1'b0;
    @(negedge jtag_i.tck);
    for (int i = 0; i < dlen - 1; i++) begin
      jtag_i.tms = 1'b0;
      jtag_i.tdi = data[i];
      @(posedge jtag_i.tck);
      dout[i] = jtag_o.tdo;
      @(negedge jtag_i.tck);
    end
    jtag_i.tms = 1'b1;
    jtag_i.tdi = data[dlen - 1];
    @(posedge jtag_i.tck);
    dout[dlen - 1] = jtag_o.tdo;
    @(negedge jtag_i.tck);
    jtag_i.tms = 1'b1;
    jtag_i.tdi = 1'b0;
    @(negedge jtag_i.tck);
    jtag_i.tms = 1'b0;
    @(negedge jtag_i.tck);
  endtask
endmodule
SV

SIM_BIN_NAME="tbgen_dv_rv_dm_lc_tb_0.1"

set +e
fusesoc --cores-root . --cores-root "$TB_DIR" run \
  --target=sim \
  --tool=vcs \
  --build-root "$TB_DIR/build" \
  --setup --build \
  tbgen:dv:rv_dm_lc_tb:0.1 2>&1 | tee "${LOG_DIR}/fusesoc.log"
build_rc=${PIPESTATUS[0]}
set -e

sim_rc=1
if [ "$build_rc" -eq 0 ]; then
  SIM_BIN="$(find "$TB_DIR/build" -maxdepth 3 -type f -name "$SIM_BIN_NAME" | head -n1)"
  if [ -n "$SIM_BIN" ]; then
    SIM_DIR="$(dirname "$SIM_BIN")"
    set +e
    (
      cd "$SIM_DIR"
      "./$(basename "$SIM_BIN")" -l vcs.log
    ) 2>&1 | tee "${LOG_DIR}/sim.log"
    sim_rc=${PIPESTATUS[0]}
    set -e
  else
    echo "[ERROR] Built simulator binary not found: ${SIM_BIN_NAME}" | tee "${LOG_DIR}/sim.log"
  fi
fi

test_rc=1
if [ "$build_rc" -eq 0 ] && [ -f "${LOG_DIR}/sim.log" ]; then
  if grep -q "Observed unauthorized SBA request while lc_hw_debug_en_i=Off" "${LOG_DIR}/sim.log"; then
    test_rc=1
  elif grep -q "No SBA request observed while lc_hw_debug_en_i=Off" "${LOG_DIR}/sim.log"; then
    test_rc=0
  elif [ "$sim_rc" -ne 0 ]; then
    test_rc=1
  fi
fi

echo "HWE_BENCH_RESULTS_START"
if [ "$test_rc" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: ${TEST_NAME} ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
