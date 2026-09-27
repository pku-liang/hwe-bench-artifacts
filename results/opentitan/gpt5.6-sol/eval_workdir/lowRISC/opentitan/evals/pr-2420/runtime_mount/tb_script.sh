#!/bin/bash
set -uo pipefail

cd /home/opentitan

TEST_NAME="prim_fifo_sync_zero_on_empty"
TB_DIR="/home/opentitan/.tb_prim_fifo_sync_empty"
COMPILE_LOG="$TB_DIR/compile.log"
RUN_LOG="$TB_DIR/run.log"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/prim_fifo_sync_empty_tb.sv" <<'EOF'
module prim_fifo_sync_empty_tb;
  logic clk_i;
  logic rst_ni;
  logic clr_i;
  logic wvalid;
  logic wready;
  logic [7:0] wdata;
  logic rvalid;
  logic rready;
  logic [7:0] rdata;
  logic depth;

  prim_fifo_sync #(
    .Width(8),
    .Depth(1)
  ) dut (
    .clk_i,
    .rst_ni,
    .clr_i,
    .wvalid,
    .wready,
    .wdata,
    .rvalid,
    .rready,
    .rdata,
    .depth
  );

  initial clk_i = 1'b0;
  always #5 clk_i = ~clk_i;

  task automatic fail(input string msg);
    begin
      $display("TB_FAIL: %s", msg);
      $fatal(1, "%s", msg);
    end
  endtask

  initial begin
    rst_ni = 1'b0;
    clr_i = 1'b0;
    wvalid = 1'b0;
    wdata = '0;
    rready = 1'b0;

    repeat (3) @(posedge clk_i);
    rst_ni = 1'b1;

    @(negedge clk_i);
    wdata = 8'hA5;
    wvalid = 1'b1;

    @(posedge clk_i);
    if (!(wvalid && wready)) fail("write handshake did not complete");

    @(negedge clk_i);
    wvalid = 1'b0;
    #1;
    if (rvalid !== 1'b1) fail($sformatf("expected rvalid after write, got %0b", rvalid));
    if (rdata !== 8'hA5) fail($sformatf("expected queued data 0xA5, got 0x%0h", rdata));

    @(negedge clk_i);
    rready = 1'b1;

    @(posedge clk_i);
    if (!(rvalid && rready)) fail("read handshake did not complete");

    @(negedge clk_i);
    rready = 1'b0;
    #1;
    $display("TB_INFO: after empty rvalid=%0b rdata=0x%0h", rvalid, rdata);
    if (rvalid !== 1'b0) fail($sformatf("expected empty FIFO rvalid=0, got %0b", rvalid));
    if (rdata !== 8'h00) fail($sformatf("expected zero output on empty FIFO, got 0x%0h", rdata));

    $display("TB_PASS");
    $finish;
  end
endmodule
EOF

set +e
/usr/bin/timeout 1800 vcs -full64 -sverilog -assert svaext \
  -timescale=1ns/1ps \
  +incdir+/home/opentitan/hw/ip/prim/rtl \
  /home/opentitan/hw/ip/prim/rtl/prim_fifo_sync.sv \
  "$TB_DIR/prim_fifo_sync_empty_tb.sv" \
  -top prim_fifo_sync_empty_tb \
  -l "$COMPILE_LOG" \
  -o "$TB_DIR/simv"
compile_rc=$?

if [ "$compile_rc" -ne 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "$compile_rc"
fi

/usr/bin/timeout 1800 "$TB_DIR/simv" -l "$RUN_LOG"
run_rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "$run_rc" -eq 0 ] && grep -q "TB_PASS" "$RUN_LOG"; then
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: $TEST_NAME ... FAIL"
echo "HWE_BENCH_RESULTS_END"
if [ "$run_rc" -ne 0 ]; then
  exit "$run_rc"
fi
exit 1
