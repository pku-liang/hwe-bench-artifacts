#!/bin/bash
set -uo pipefail

cd /home/rocket-chip

test_name="async_reset_reg_startup"
work_dir="/home/rocket-chip/.hwe_bench/pr-1330"
tool_root="/home/rocket-chip/.hwe_tools/iverilog/root/usr/bin"
iverilog_bin="$tool_root/iverilog"
vvp_bin="$tool_root/vvp"
tb_file="$work_dir/tb_async_reset_reg.v"
compile_log="$work_dir/${test_name}_compile.log"
run_log="$work_dir/${test_name}_run.log"
sim_bin="$work_dir/${test_name}.out"

mkdir -p "$work_dir"

cat > "$tb_file" <<'EOF'
`timescale 1ns/1ps

module tb;
  reg d = 1'b1;
  wire q;
  reg en = 1'b0;
  reg clk = 1'b0;
  reg rst = 1'b1;

  AsyncResetReg dut(.d(d), .q(q), .en(en), .clk(clk), .rst(rst));

  always #5 clk = ~clk;

  initial begin
    #1;
    if (q !== 1'b0) begin
      $display("FAIL: q should be 0 while reset is asserted, got %b", q);
      $fatal;
    end

    #9;
    rst = 1'b0;
    en = 1'b1;

    #10;
    if (q !== 1'b1) begin
      $display("FAIL: q should capture d after reset, got %b", q);
      $fatal;
    end

    $display("PASS");
    $finish;
  end
endmodule
EOF

rc=0

echo "HWE_BENCH_RESULTS_START"

if [[ ! -x "$iverilog_bin" || ! -x "$vvp_bin" ]]; then
  echo "FAIL: local Icarus Verilog toolchain is missing under $tool_root" > "$run_log"
  cat "$run_log"
  echo "TEST: $test_name ... FAIL"
  rc=1
else
  rm -f "$compile_log" "$run_log" "$sim_bin"

  if "$iverilog_bin" -g2012 \
      -DRANDOMIZE_REG_INIT \
      -DRANDOMIZE_GARBAGE_ASSIGN \
      -DRANDOMIZE_INVALID_ASSIGN \
      -DRANDOMIZE_MEM_INIT \
      -o "$sim_bin" \
      "$tb_file" \
      /home/rocket-chip/src/main/resources/vsrc/AsyncResetReg.v >"$compile_log" 2>&1 \
      && "$vvp_bin" "$sim_bin" >"$run_log" 2>&1; then
    cat "$run_log"
    echo "TEST: $test_name ... PASS"
  else
    [[ -s "$compile_log" ]] && cat "$compile_log"
    [[ -s "$run_log" ]] && cat "$run_log"
    echo "TEST: $test_name ... FAIL"
    rc=1
  fi
fi

echo "HWE_BENCH_RESULTS_END"

exit "$rc"
