#!/bin/bash
cd /home/opentitan || exit 1
set +e

TEST_NAME="rstmgr_scan_bypass"
TB_DIR="/home/opentitan/.tb_rstmgr_scan_bypass"
CORE_DIR="${TB_DIR}/core"
BUILD_DIR="${TB_DIR}/build"
LOG_DIR="${TB_DIR}/logs"
RUN_LOG="${LOG_DIR}/run.log"

report_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_DIR}"
mkdir -p "${CORE_DIR}/tb" "${BUILD_DIR}" "${LOG_DIR}"

cat > "${CORE_DIR}/rstmgr_scan_bypass_tb.core" <<'EOF'
CAPI=2:
name: "lowrisc:dv:rstmgr_scan_bypass_tb:0.1"
description: "Minimal rstmgr scan reset bypass testbench"
filesets:
  files_dv:
    depend:
      - lowrisc:ip:pwrmgr_only_reg:0.1
      - lowrisc:ip:rstmgr:0.1
    files:
      - tb/rstmgr_scan_bypass_tb.sv
    file_type: systemVerilogSource

targets:
  sim:
    default_tool: vcs
    toplevel: rstmgr_scan_bypass_tb
    filesets:
      - files_dv
EOF

cat > "${CORE_DIR}/tb/rstmgr_scan_bypass_tb.sv" <<'EOF'
module rstmgr_scan_bypass_tb;
  import pwrmgr_pkg::*;
  import rstmgr_pkg::*;

  logic clk_i;
  logic clk_main_i;
  logic clk_io_i;
  logic clk_usb_i;
  logic clk_aon_i;
  logic rst_ni;
  logic scan_rst_ni;
  logic scanmode_i;

  tlul_pkg::tl_h2d_t tl_i;
  tlul_pkg::tl_d2h_t tl_o;
  pwr_rst_req_t pwr_i;
  pwr_rst_rsp_t pwr_o;
  rstmgr_ast_t ast_i;
  rstmgr_cpu_t cpu_i;
  rstmgr_peri_t peri_i;
  rstmgr_out_t resets_o;

  logic [8:0] resets_bits;

  assign resets_bits = resets_o;

  always #5 clk_i = ~clk_i;
  always #4 clk_main_i = ~clk_main_i;
  always #6 clk_io_i = ~clk_io_i;
  always #7 clk_usb_i = ~clk_usb_i;
  always #3 clk_aon_i = ~clk_aon_i;

  rstmgr u_dut (
    .clk_i,
    .rst_ni,
    .clk_main_i,
    .clk_io_i,
    .clk_usb_i,
    .clk_aon_i,
    .tl_i,
    .tl_o,
    .pwr_i,
    .pwr_o,
    .ast_i,
    .cpu_i,
    .peri_i,
    .resets_o,
    .scan_rst_ni,
    .scanmode_i
  );

  task automatic fail_test(input string msg);
    $display("TB_FAIL: %s", msg);
    $fatal(1, "%s", msg);
  endtask

  initial begin
    clk_i = 0;
    clk_main_i = 0;
    clk_io_i = 0;
    clk_usb_i = 0;
    clk_aon_i = 0;
    rst_ni = 0;
    scan_rst_ni = 1;
    scanmode_i = 0;

    tl_i = '0;
    pwr_i = '0;
    pwr_i.reset_cause = ResetNone;
    ast_i = RSTMGR_AST_DEFAULT;
    cpu_i = RSTMGR_CPU_DEFAULT;
    peri_i = RSTMGR_PERI_DEFAULT;

    repeat (6) @(posedge clk_i);
    rst_ni = 1;

    repeat (20) @(posedge clk_i);
    scanmode_i = 1'b1;
    scan_rst_ni = 1'b0;
    #1;
    if (resets_bits !== 9'h000) begin
      fail_test($sformatf("scan reset bypass did not force zeros, got %h", resets_bits));
    end

    scan_rst_ni = 1'b1;
    #1;
    if (resets_bits !== 9'h1ff) begin
      fail_test($sformatf("scan reset bypass did not release to ones, got %h", resets_bits));
    end

    $display("TB_PASS: reset bypass behaves as expected");
    $finish;
  end
endmodule
EOF

timeout --foreground 1700s \
  fusesoc --cores-root /home/opentitan --cores-root "${CORE_DIR}" \
  run --no-export --build-root "${BUILD_DIR}" \
  --target sim --tool vcs lowrisc:dv:rstmgr_scan_bypass_tb:0.1 \
  >"${RUN_LOG}" 2>&1
rc=$?

if [ "${rc}" -eq 0 ]; then
  report_result "PASS"
  exit 0
else
  tail -n 40 "${RUN_LOG}"
  report_result "FAIL"
  exit "${rc}"
fi
