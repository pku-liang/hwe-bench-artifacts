#!/bin/bash
cd /home/opentitan
set -uo pipefail

TEST_NAME="prim_packer_backpressure_wrap"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
TB_SRC="${TB_DIR}/prim_packer_bug_tb.sv"
COMPILE_LOG="${TB_DIR}/compile.log"
RUN_LOG="${TB_DIR}/run.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_SRC}" <<'EOF'
`timescale 1ns/1ps
`include "hw/ip/prim/rtl/prim_assert.sv"
`include "hw/ip/prim/rtl/prim_packer.sv"

module prim_packer_bug_tb;
  logic clk;
  logic rst_ni;
  logic valid_i;
  logic [3:0] data_i;
  logic [3:0] mask_i;
  logic ready_o;
  logic valid_o;
  logic [3:0] data_o;
  logic [3:0] mask_o;
  logic ready_i;
  logic flush_i;
  logic flush_done_o;

  prim_packer #(
    .InW(4),
    .OutW(4)
  ) dut (
    .clk_i(clk),
    .rst_ni(rst_ni),
    .valid_i(valid_i),
    .data_i(data_i),
    .mask_i(mask_i),
    .ready_o(ready_o),
    .valid_o(valid_o),
    .data_o(data_o),
    .mask_o(mask_o),
    .ready_i(ready_i),
    .flush_i(flush_i),
    .flush_done_o(flush_done_o)
  );

  always #5 clk = ~clk;

  task automatic check_or_fail(bit cond, string msg);
    if (!cond) begin
      $display("TB_ERROR: %s", msg);
      $fatal(1, msg);
    end
  endtask

  initial begin
    clk = 0;
    rst_ni = 0;
    valid_i = 0;
    data_i = '0;
    mask_i = '0;
    ready_i = 0;
    flush_i = 0;

    repeat (2) @(posedge clk);
    rst_ni = 1;

    @(negedge clk);
    valid_i = 1;
    data_i = 4'ha;
    mask_i = 4'hf;
    ready_i = 0;

    @(posedge clk);
    #1;
    $display("TB_STATE cycle1_post valid_o=%0b ready_o=%0b data_o=0x%0h mask_o=0x%0h",
             valid_o, ready_o, data_o, mask_o);
    check_or_fail(valid_o === 1'b1,
                  "valid_o should stay asserted while a full output word is pending");
    check_or_fail(ready_o === 1'b0,
                  "ready_o should deassert when backpressure holds a full output word");

    valid_i = 0;
    @(posedge clk);
    #1;
    check_or_fail(valid_o === 1'b1,
                  "valid_o should remain asserted until downstream accepts the pending word");

    @(negedge clk);
    ready_i = 1;
    @(posedge clk);
    #1;
    check_or_fail(valid_o === 1'b0,
                  "valid_o should clear after downstream accepts the pending word");

    $display("TB_PASS");
    $finish;
  end
endmodule
EOF

vcs -full64 -sverilog -assert svaext \
  +incdir+/home/opentitan \
  "${TB_SRC}" \
  -l "${COMPILE_LOG}" \
  -o "${TB_DIR}/simv"
compile_rc=$?

if [[ ${compile_rc} -ne 0 ]]; then
  emit_result "FAIL"
  exit ${compile_rc}
fi

"${TB_DIR}/simv" -l "${RUN_LOG}"
run_rc=$?

if [[ ${run_rc} -eq 0 ]] && \
   grep -q "TB_PASS" "${RUN_LOG}" && \
   ! grep -Eq "TB_ERROR:|^Fatal:" "${RUN_LOG}"; then
  emit_result "PASS"
else
  if [[ ${run_rc} -eq 0 ]]; then
    run_rc=1
  fi
  emit_result "FAIL"
fi

exit ${run_rc}
