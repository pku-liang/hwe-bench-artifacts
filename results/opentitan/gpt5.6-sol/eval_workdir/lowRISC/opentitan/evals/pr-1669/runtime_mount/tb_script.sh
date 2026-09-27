#!/bin/bash
cd /home/opentitan || exit 1
set +e

TEST_NAME="spi_device_async_fifo_reset_no_sck"
TB_DIR="/home/opentitan/.tb_spi_device_async_reset"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/tb.sv" <<'EOF'
module tb;
  import tlul_pkg::*;

  logic clk = 1'b0;
  logic rst_n = 1'b0;
  tl_h2d_t tl_i;
  tl_d2h_t tl_o;
  logic cio_sck_i = 1'b0;
  logic cio_csb_i = 1'b1;
  logic cio_mosi_i = 1'b0;
  logic cio_miso_o;
  logic cio_miso_en_o;
  logic intr_rxf_o;
  logic intr_rxlvl_o;
  logic intr_txlvl_o;
  logic intr_rxerr_o;
  logic intr_rxoverflow_o;
  logic intr_txunderflow_o;

  always #5 clk = ~clk;

  spi_device dut (
    .clk_i(clk),
    .rst_ni(rst_n),
    .tl_i(tl_i),
    .tl_o(tl_o),
    .cio_sck_i(cio_sck_i),
    .cio_csb_i(cio_csb_i),
    .cio_miso_o(cio_miso_o),
    .cio_miso_en_o(cio_miso_en_o),
    .cio_mosi_i(cio_mosi_i),
    .intr_rxf_o(intr_rxf_o),
    .intr_rxlvl_o(intr_rxlvl_o),
    .intr_txlvl_o(intr_txlvl_o),
    .intr_rxerr_o(intr_rxerr_o),
    .intr_rxoverflow_o(intr_rxoverflow_o),
    .intr_txunderflow_o(intr_txunderflow_o),
    .scanmode_i(1'b0)
  );

  initial begin
    tl_i = '0;
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    repeat (6) @(posedge clk);

    if ($isunknown(dut.rxf_full_syncd) || $isunknown(dut.txf_empty_syncd) ||
        dut.rxf_full_syncd !== 1'b0 || dut.txf_empty_syncd !== 1'b1) begin
      $display("SPI_RESET_CHECK_FAIL rxf_full_syncd=%b txf_empty_syncd=%b rxf_full_q=%b txf_empty_q=%b",
               dut.rxf_full_syncd, dut.txf_empty_syncd, dut.rxf_full_q, dut.txf_empty_q);
      $fatal(1, "status sync values invalid without spi clock");
    end

    $display("SPI_RESET_CHECK_PASS rxf_full_syncd=%b txf_empty_syncd=%b",
             dut.rxf_full_syncd, dut.txf_empty_syncd);
    $finish;
  end
endmodule
EOF

cat > "$TB_DIR/files.f" <<'EOF'
/home/opentitan/hw/ip/prim/rtl/prim_pkg.sv
/home/opentitan/hw/ip/prim/rtl/prim_assert.sv
/home/opentitan/hw/ip/prim/rtl/prim_fifo_async.sv
/home/opentitan/hw/ip/prim/rtl/prim_fifo_sync.sv
/home/opentitan/hw/ip/prim/rtl/prim_flop_2sync.sv
/home/opentitan/hw/ip/prim/abstract/prim_clock_mux2.sv
/home/opentitan/hw/ip/prim/rtl/prim_clock_inverter.sv
/home/opentitan/hw/ip/prim/rtl/prim_pulse_sync.sv
/home/opentitan/hw/ip/prim/rtl/prim_arbiter_ppc.sv
/home/opentitan/hw/ip/prim/rtl/prim_sram_arbiter.sv
/home/opentitan/hw/ip/prim/rtl/prim_secded_39_32_enc.sv
/home/opentitan/hw/ip/prim/rtl/prim_secded_39_32_dec.sv
/home/opentitan/hw/ip/prim/abstract/prim_ram_2p.sv
/home/opentitan/hw/ip/prim_generic/rtl/prim_generic_clock_mux2.sv
/home/opentitan/hw/ip/prim_generic/rtl/prim_generic_ram_2p.sv
/home/opentitan/hw/ip/prim/rtl/prim_ram_2p_adv.sv
/home/opentitan/hw/ip/prim/rtl/prim_subreg.sv
/home/opentitan/hw/ip/prim/rtl/prim_subreg_ext.sv
/home/opentitan/hw/top_earlgrey/rtl/top_pkg.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_pkg.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_err.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_fifo_async.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_fifo_sync.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_err_resp.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_socket_1n.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_socket_m1.sv
/home/opentitan/hw/ip/tlul/rtl/sram2tlul.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_adapter_reg.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_adapter_sram.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_device_reg_pkg.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_device_reg_top.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_device_pkg.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_fwm_rxf_ctrl.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_fwm_txf_ctrl.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_fwmode.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_device.sv
/home/opentitan/.tb_spi_device_async_reset/tb.sv
EOF

vcs -full64 -sverilog -timescale=1ns/1ps -top tb \
  +incdir+/home/opentitan/hw/ip/prim/rtl \
  -o "$TB_DIR/simv" \
  -f "$TB_DIR/files.f" \
  -l "$TB_DIR/compile.log"
compile_rc=$?

if [ $compile_rc -ne 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit $compile_rc
fi

"$TB_DIR/simv" -l "$TB_DIR/run.log"
run_rc=$?

if [ $run_rc -eq 0 ] && \
   grep -q "SPI_RESET_CHECK_PASS" "$TB_DIR/run.log" && \
   ! grep -q "SPI_RESET_CHECK_FAIL" "$TB_DIR/run.log"; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: $TEST_NAME ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
