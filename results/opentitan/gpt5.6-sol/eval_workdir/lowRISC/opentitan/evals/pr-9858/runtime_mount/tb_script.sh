#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="spi_host_output_en_reset"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
BUILD_DIR="${TB_DIR}/build"
RUN_LOG="${TB_DIR}/fusesoc_run.log"
SIM_LOG="${BUILD_DIR}/default-vcs/vcs.log"

mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/tb.sv" <<'SV'
module tb;
  import spi_host_reg_pkg::*;

  logic clk_i = 0;
  logic rst_ni = 0;
  tlul_pkg::tl_h2d_t tl_i = '0;
  tlul_pkg::tl_d2h_t tl_o;
  prim_alert_pkg::alert_rx_t [NumAlerts-1:0] alert_rx_i = '{default:'0};
  prim_alert_pkg::alert_tx_t [NumAlerts-1:0] alert_tx_o;
  logic cio_sck_o;
  logic cio_sck_en_o;
  logic [NumCS-1:0] cio_csb_o;
  logic [NumCS-1:0] cio_csb_en_o;
  logic [3:0] cio_sd_o;
  logic [3:0] cio_sd_en_o;
  logic [3:0] cio_sd_i = '0;
  spi_device_pkg::passthrough_req_t passthrough_i = '0;
  spi_device_pkg::passthrough_rsp_t passthrough_o;
  logic intr_error_o;
  logic intr_spi_event_o;

  spi_host dut (
    .clk_i,
    .rst_ni,
    .tl_i,
    .tl_o,
    .alert_rx_i,
    .alert_tx_o,
    .cio_sck_o,
    .cio_sck_en_o,
    .cio_csb_o,
    .cio_csb_en_o,
    .cio_sd_o,
    .cio_sd_en_o,
    .cio_sd_i,
    .passthrough_i,
    .passthrough_o,
    .intr_error_o,
    .intr_spi_event_o
  );

  always #5 clk_i = ~clk_i;

  initial begin
    repeat (5) @(posedge clk_i);
    rst_ni = 1'b1;
    repeat (5) @(posedge clk_i);
    $display("INFO sck_en=%0b csb_en=%0h sd_en=%0h", cio_sck_en_o, cio_csb_en_o, cio_sd_en_o);
    if (cio_sck_en_o !== 1'b0 || cio_csb_en_o !== '0 || cio_sd_en_o !== 4'h0) begin
      $fatal(1, "TB_RESULT: FAIL SPI host outputs are unexpectedly enabled after reset");
    end
    $display("TB_RESULT: PASS output enables are disabled after reset");
    $finish;
  end
endmodule
SV

cat > "${TB_DIR}/spi_host_output_en_tb.core" <<'CORE'
CAPI=2:
name: "tb:spi_host_output_en:0.1"
description: "Minimal SPI_HOST output-enable regression"
filesets:
  files_dv:
    depend:
      - lowrisc:ip:spi_host:0.1
    files:
      - tb.sv
    file_type: systemVerilogSource
targets:
  default:
    filesets:
      - files_dv
    toplevel: tb
CORE

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Reuse tool locations prepared by the harness environment.
  source /etc/opentitan_tools_path.sh
fi

rm -rf "${BUILD_DIR}"

set +e
timeout 1700s fusesoc \
  --cores-root /home/opentitan \
  --cores-root "${TB_DIR}" \
  run --no-export \
  --build-root "${BUILD_DIR}" \
  --target=default \
  --tool=vcs \
  tb:spi_host_output_en:0.1 \
  2>&1 | tee "${RUN_LOG}"
rc=${PIPESTATUS[0]}
set -e

if [[ -f "${SIM_LOG}" ]]; then
  grep 'TB_RESULT:' "${SIM_LOG}" || true
fi

sim_status="missing"
if [[ -f "${SIM_LOG}" ]]; then
  if grep -q '^TB_RESULT: FAIL ' "${SIM_LOG}"; then
    sim_status="fail"
  elif grep -q '^TB_RESULT: PASS ' "${SIM_LOG}"; then
    sim_status="pass"
  fi
fi

echo "HWE_BENCH_RESULTS_START"

if [[ ${rc} -eq 124 ]]; then
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 124
fi

if [[ ${rc} -ne 0 ]]; then
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "${rc}"
fi

if [[ "${sim_status}" == "pass" ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: ${TEST_NAME} ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
