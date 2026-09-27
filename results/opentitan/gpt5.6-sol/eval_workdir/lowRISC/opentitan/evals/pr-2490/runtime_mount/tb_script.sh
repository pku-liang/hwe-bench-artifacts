#!/bin/bash
cd /home/opentitan || exit 1
set +e

TB_NAME="prim_arbiter_tree_fairness"
TB_DIR="/home/opentitan/.tb_prim_arbiter_tree_fairness"
COMPILE_LOG="$TB_DIR/compile.log"
RUN_LOG="$TB_DIR/run.log"
VCS_OUT="$TB_DIR/vcs.out"

mkdir -p "$TB_DIR"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TB_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

cat > "$TB_DIR/arbiter_fairness_tb.sv" <<'EOF'
module arbiter_fairness_tb;
  localparam int N = 4;
  localparam int DW = 1;

  logic clk_i;
  logic rst_ni;
  logic [N-1:0] req_i;
  logic [DW-1:0] data_i [N];
  logic [N-1:0] gnt_o;
  logic [$clog2(N)-1:0] idx_o;
  logic valid_o;
  logic [DW-1:0] data_o;
  logic ready_i;
  integer grant_count;
  integer i;
  integer expected [0:5];

  prim_arbiter_tree #(
    .N(N),
    .DW(DW)
  ) dut (
    .clk_i,
    .rst_ni,
    .req_i,
    .data_i,
    .gnt_o,
    .idx_o,
    .valid_o,
    .data_o,
    .ready_i
  );

  initial clk_i = 1'b0;
  always #5 clk_i = ~clk_i;

  initial begin
    expected[0] = 0;
    expected[1] = 1;
    expected[2] = 2;
    expected[3] = 0;
    expected[4] = 1;
    expected[5] = 2;
    for (i = 0; i < N; i++) begin
      data_i[i] = '0;
    end

    rst_ni = 1'b0;
    req_i = '0;
    ready_i = 1'b1;
    grant_count = 0;

    repeat (2) @(posedge clk_i);
    @(negedge clk_i);
    rst_ni = 1'b1;
    req_i = 4'b0111;
  end

  always @(posedge clk_i) begin
    if (rst_ni && valid_o && ready_i) begin
      $display("TRACE grant[%0d]=%0d gnt=%b", grant_count, idx_o, gnt_o);
      if (grant_count < 6) begin
        if (idx_o !== expected[grant_count]) begin
          $fatal(1, "grant[%0d] expected %0d got %0d", grant_count, expected[grant_count], idx_o);
        end
      end
      grant_count <= grant_count + 1;
      if (grant_count == 5) begin
        $display("TB_PASS observed expected round-robin order");
        $finish;
      end
    end
  end

  initial begin
    repeat (20) @(posedge clk_i);
    $fatal(1, "timeout waiting for six grants");
  end
endmodule
EOF

rm -rf "$TB_DIR"/simv* "$TB_DIR"/csrc "$TB_DIR"/ucli.key "$COMPILE_LOG" "$RUN_LOG" "$VCS_OUT"

vcs -full64 -sverilog -licqueue +define+SYNTHESIS \
  +incdir+/home/opentitan/hw/ip/prim/rtl \
  -l "$COMPILE_LOG" \
  -o "$TB_DIR/simv" \
  /home/opentitan/hw/ip/prim/rtl/prim_arbiter_tree.sv \
  "$TB_DIR/arbiter_fairness_tb.sv" \
  >"$VCS_OUT" 2>&1
compile_rc=$?

if [ $compile_rc -ne 0 ]; then
  cat "$VCS_OUT"
  emit_result FAIL
  exit $compile_rc
fi

"$TB_DIR/simv" 2>&1 | tee "$RUN_LOG"
run_rc=${PIPESTATUS[0]}

if [ $run_rc -eq 0 ] && grep -q "TB_PASS observed expected round-robin order" "$RUN_LOG"; then
  emit_result PASS
  exit 0
else
  emit_result FAIL
  exit 1
fi
