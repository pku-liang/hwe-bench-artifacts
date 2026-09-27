#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="spid_passthrough_upload_dynamic"
TB_ROOT="/home/opentitan/.tb_spid_passthrough_upload_dynamic"
SCRATCH_ROOT="${TB_ROOT}/scratch"
BUILD_LOG="${TB_ROOT}/build.log"
RUN_LOG="${TB_ROOT}/run.log"
SIM_DIR="${SCRATCH_ROOT}/HEAD/spid_passthrough-sim-vcs/default"

rm -rf "${TB_ROOT}"
mkdir -p "${TB_ROOT}"

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Keep tool binaries on PATH when the harness replays the script.
  source /etc/opentitan_tools_path.sh
fi

python - <<'PY'
from pathlib import Path
import re

host_path = Path("hw/ip/spi_device/pre_dv/program/prog_passthrough_host.sv")
host_text = host_path.read_text(encoding="utf-8")
host_old = """  static task test_upload(output bit pass);
    SpiTransProgram trans;
    // Sequence
"""
host_new = """  static task test_upload(output bit pass);
    SpiTransProgram trans;
    pass = 1'b 1;

    // Sequence
"""
if host_old in host_text:
    host_text = host_text.replace(host_old, host_new, 1)
elif host_new not in host_text:
    raise SystemExit("host upload task patch point not found")
host_path.write_text(host_text, encoding="utf-8")

sw_path = Path("hw/ip/spi_device/pre_dv/program/prog_passthrough_sw.sv")
sw_text = sw_path.read_text(encoding="utf-8")
sw_new = """  static task test_upload();
    automatic logic [31:0] tl_rdata;
    automatic logic [ 7:0] opcode;

    wait(intr.upload_cmdfifo_not_empty);

    tlul_read(
      clk, h2d, d2h,
      32'(spi_device_reg_pkg::SPI_DEVICE_UPLOAD_CMDFIFO_OFFSET),
      tl_rdata
    );

    opcode = tl_rdata[7:0];
    $display("SW: Received Command: %2Xh", opcode);
    if (opcode != spi_device_pkg::CmdChipErase) begin
      $fatal(1, "SW: Unexpected Command: %2Xh / EXP(%2Xh)",
        opcode, spi_device_pkg::CmdChipErase);
    end

    tlul_write(
      clk, h2d, d2h,
      32'(spi_device_reg_pkg::SPI_DEVICE_INTR_STATE_OFFSET),
      1 << BitCmdfifoNotEmpty,
      4'b 1111
    );

    tlul_read(
      clk, h2d, d2h,
      32'(spi_device_reg_pkg::SPI_DEVICE_UPLOAD_STATUS_OFFSET),
      tl_rdata
    );
    if (tl_rdata[4:0] != 0) begin
      $display("SW: CMDFIFO not empty after fetching: %2d", tl_rdata[4:0]);
    end

    #3us;
    @(negedge clk);

    tlul_rmw(
      clk, h2d, d2h,
      32'(spi_device_reg_pkg::SPI_DEVICE_FLASH_STATUS_OFFSET),
      32'h 0,
      32'h 1
    );

    wait(intr.upload_cmdfifo_not_empty);

    tlul_read(
      clk, h2d, d2h,
      32'(spi_device_reg_pkg::SPI_DEVICE_UPLOAD_CMDFIFO_OFFSET),
      tl_rdata
    );

    opcode = tl_rdata[7:0];
    $display("SW: Received Command: %2Xh", opcode);
    if (opcode != spi_device_pkg::CmdPageProgram) begin
      $fatal(1, "SW: Unexpected Command: %2Xh / EXP(%2Xh)",
        opcode, spi_device_pkg::CmdPageProgram);
    end

  endtask : test_upload
"""
sw_pattern = re.compile(
    r"  static task test_upload\(\);\n.*?  endtask : test_upload\n",
    re.DOTALL,
)
if sw_pattern.search(sw_text):
    sw_text = sw_pattern.sub(sw_new, sw_text, count=1)
elif sw_new not in sw_text:
    raise SystemExit("sw upload task patch point not found")
sw_path.write_text(sw_text, encoding="utf-8")
PY

set +e
timeout 1800 bash -lc "
  set -euo pipefail
  ./util/dvsim/dvsim.py \
    hw/ip/spi_device/pre_dv/spid_passthrough_sim_cfg.hjson \
    -i spid_passthrough_upload \
    -t vcs \
    --build-only \
    --fixed-seed 1 \
    --build-seed 1 \
    --scratch-root '${SCRATCH_ROOT}' \
    >'${BUILD_LOG}' 2>&1

  cd '${SIM_DIR}'
  ./simv +ntb_random_seed=1 +TESTNAME=upload -l '${RUN_LOG}' >/dev/null 2>&1
"
flow_rc=$?
set -e

result="FAIL"
exit_code=1

if [[ ${flow_rc} -eq 0 ]] && [[ -f "${RUN_LOG}" ]] && \
   grep -q "TEST PASSED CHECKS" "${RUN_LOG}" && ! grep -q "Fatal:" "${RUN_LOG}"; then
  result="PASS"
  exit_code=0
fi

if [[ -f "${BUILD_LOG}" ]]; then
  cat "${BUILD_LOG}"
fi

if [[ -f "${RUN_LOG}" ]]; then
  cat "${RUN_LOG}"
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: ${TEST_NAME} ... ${result}"
echo "HWE_BENCH_RESULTS_END"

exit "${exit_code}"
