#!/bin/bash
cd /home/opentitan || exit 1
set -uo pipefail

TEST_NAME="prim_sha2_hash_stop_hang"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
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

cat > "${TB_DIR}/tb.sv" <<'EOF'
module tb;
  import prim_sha2_pkg::*;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;

  logic              wipe_secret_i = 1'b0;
  sha_word32_t       wipe_v_i = '0;
  logic              fifo_rvalid_i = 1'b0;
  sha_fifo64_t       fifo_rdata_i = '0;
  logic              fifo_rready_o;
  logic              sha_en_i = 1'b0;
  logic              hash_start_i = 1'b0;
  logic              hash_stop_i = 1'b0;
  logic              hash_continue_i = 1'b0;
  digest_mode_e      digest_mode_i = SHA2_256;
  logic              hash_process_i = 1'b0;
  logic              hash_done_o;
  logic [63:0]       message_length_i = 64'd512;
  sha_word64_t [7:0] digest_i = '{default: '0};
  logic [7:0]        digest_we_i = '0;
  sha_word64_t [7:0] digest_o;
  logic              digest_on_blk_o;
  fifoctl_state_e    fifo_st_o;
  logic              hash_running_o;
  logic              idle_o;

  logic saw_hash_done;

  prim_sha2 #(
    .MultimodeEn(0)
  ) dut (
    .clk_i,
    .rst_ni,
    .wipe_secret_i,
    .wipe_v_i,
    .fifo_rvalid_i,
    .fifo_rdata_i,
    .fifo_rready_o,
    .sha_en_i,
    .hash_start_i,
    .hash_stop_i,
    .hash_continue_i,
    .digest_mode_i,
    .hash_process_i,
    .hash_done_o,
    .message_length_i,
    .digest_i,
    .digest_we_i,
    .digest_o,
    .digest_on_blk_o,
    .fifo_st_o,
    .hash_running_o,
    .idle_o
  );

  always #1 clk_i = ~clk_i;

  always @(posedge clk_i) begin
    if (hash_done_o) begin
      saw_hash_done <= 1'b1;
      $display("INFO: hash_done asserted at t=%0t fifo_st=%0d idle=%0b", $time, fifo_st_o, idle_o);
    end
  end

  task automatic pulse_hash_start();
    begin
      hash_start_i <= 1'b1;
      @(posedge clk_i);
      hash_start_i <= 1'b0;
    end
  endtask

  task automatic pulse_hash_stop();
    begin
      hash_stop_i <= 1'b1;
      @(posedge clk_i);
      hash_stop_i <= 1'b0;
    end
  endtask

  task automatic send_word(input logic [31:0] word);
    begin
      fifo_rdata_i.data <= {32'h0, word};
      fifo_rdata_i.mask <= 8'h0f;
      fifo_rvalid_i <= 1'b1;
      do begin
        @(posedge clk_i);
      end while (!fifo_rready_o);
      fifo_rvalid_i <= 1'b0;
      fifo_rdata_i <= '0;
      @(posedge clk_i);
    end
  endtask

  initial begin
    saw_hash_done = 1'b0;
    repeat (5) @(posedge clk_i);
    rst_ni <= 1'b1;
    repeat (2) @(posedge clk_i);

    sha_en_i <= 1'b1;
    repeat (2) @(posedge clk_i);

    pulse_hash_start();

    for (int i = 0; i < 16; i++) begin
      send_word(32'h1000_0000 + i);
    end

    repeat (70) @(posedge clk_i);
    pulse_hash_stop();

    repeat (200) begin
      @(posedge clk_i);
      if (saw_hash_done && idle_o) begin
        $display("RUNTIME PASS: hash_done observed and DUT returned to idle");
        $finish;
      end
    end

    $display("RUNTIME FAIL: timeout waiting for hash_done+idle fifo_st=%0d idle=%0b hash_done=%0b digest_on_blk=%0b",
             fifo_st_o, idle_o, hash_done_o, digest_on_blk_o);
    $fatal(1);
  end
endmodule
EOF

vcs -full64 -sverilog \
  +incdir+/home/opentitan/hw/ip/prim/rtl \
  -top tb \
  -o "${TB_DIR}/simv" \
  -Mdir="${TB_DIR}/csrc" \
  /home/opentitan/hw/ip/prim/rtl/prim_sha2_pkg.sv \
  /home/opentitan/hw/ip/prim/rtl/prim_sha2_pad.sv \
  /home/opentitan/hw/ip/prim/rtl/prim_sha2.sv \
  "${TB_DIR}/tb.sv" \
  -l "${COMPILE_LOG}"
compile_rc=$?
if [ "${compile_rc}" -ne 0 ]; then
  emit_result "FAIL"
  exit "${compile_rc}"
fi

"${TB_DIR}/simv" | tee "${RUN_LOG}"
run_rc=${PIPESTATUS[0]}

if [ "${run_rc}" -eq 0 ] && \
   grep -q "RUNTIME PASS:" "${RUN_LOG}" && \
   ! grep -q "RUNTIME FAIL:" "${RUN_LOG}"; then
  emit_result "PASS"
  exit 0
fi

emit_result "FAIL"
exit 1
