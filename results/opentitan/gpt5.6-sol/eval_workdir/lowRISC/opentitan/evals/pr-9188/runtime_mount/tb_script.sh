#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="mubi_sync_stability"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
RUN_LOG="${TB_DIR}/run.log"
CORE_NAME="lowrisc:dv:${TEST_NAME}:0.1"
BUILD_DIR="/home/opentitan/build/lowrisc_dv_${TEST_NAME}_0.1"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_DIR}" "${BUILD_DIR}"
mkdir -p "${TB_DIR}/tb"

cat > "${TB_DIR}/${TEST_NAME}.core" <<'EOF'
CAPI=2:
name: "lowrisc:dv:mubi_sync_stability:0.1"
description: "Minimal VCS testbench for prim_mubi4_sync StabilityCheck"
filesets:
  files_rtl:
    depend:
      - lowrisc:prim:all:0.1
      - lowrisc:prim:mubi:0.1
      - lowrisc:prim:sec_anchor:0.1
    file_type: systemVerilogSource

  files_dv:
    files:
      - tb/mubi_sync_stability_tb.sv
    file_type: systemVerilogSource

targets:
  sim:
    default_tool: vcs
    toplevel: mubi_sync_stability_tb
    filesets:
      - files_rtl
      - files_dv
    tools:
      vcs:
        vcs_options:
          - +warn=noLNX_OS_VERUN
EOF

cat > "${TB_DIR}/tb/mubi_sync_stability_tb.sv" <<'EOF'
module mubi_sync_stability_tb;
  import prim_mubi_pkg::*;

  logic clk_i;
  logic rst_ni;
  mubi4_t mubi_i;
  mubi4_t [0:0] mubi_o;

  prim_mubi4_sync #(
    .NumCopies(1),
    .AsyncOn(1'b1),
    .StabilityCheck(1'b1),
    .ResetValue(MuBi4False)
  ) dut (
    .clk_i,
    .rst_ni,
    .mubi_i,
    .mubi_o
  );

  always #5 clk_i = ~clk_i;

  task automatic expect_value(input string step, input mubi4_t expected);
    #1;
    if (mubi_o[0] !== expected) begin
      $error("%s expected %h got %h", step, expected, mubi_o[0]);
      $fatal(1);
    end
  endtask

  initial begin
    clk_i = 1'b0;
    rst_ni = 1'b0;
    mubi_i = MuBi4False;

    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;

    repeat (3) begin
      @(posedge clk_i);
      expect_value("warmup", MuBi4False);
    end

    @(negedge clk_i);
    mubi_i = mubi4_t'(4'h6);
    @(posedge clk_i);
    expect_value("invalid_seen_stage1", MuBi4False);

    @(negedge clk_i);
    mubi_i = MuBi4True;
    @(posedge clk_i);
    expect_value("invalid_filtered", MuBi4False);

    @(posedge clk_i);
    expect_value("first_true_filtered", MuBi4False);

    @(posedge clk_i);
    expect_value("stable_true_visible", MuBi4True);

    $display("MUBI_SYNC_STABILITY_TEST_PASS");
    $finish;
  end
endmodule
EOF

set +e
fusesoc --cores-root=. --cores-root="${TB_DIR}" run --target=sim --tool=vcs "${CORE_NAME}" 2>&1 | tee "${RUN_LOG}"
cmd_rc=${PIPESTATUS[0]}
set -e

echo "INFO: fusesoc_rc=${cmd_rc}"

if grep -q "MUBI_SYNC_STABILITY_TEST_PASS" "${RUN_LOG}"; then
  emit_result "PASS"
  exit 0
fi

emit_result "FAIL"
exit 1
