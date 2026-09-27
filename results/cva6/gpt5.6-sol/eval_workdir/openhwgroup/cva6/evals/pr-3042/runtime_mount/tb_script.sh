#!/bin/bash
set -u

cd /home/cva6 || exit 1

TEST_NAME="cv64a60ax_config_contract"
TB_DIR="/home/cva6/.tb_cv64a60ax_config"
BUILD_LOG="$TB_DIR/build.log"
RUN_LOG="$TB_DIR/run.log"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

VERILATOR_SCRIPT=""
if [ -f "verif/regress/install-verilator.sh" ]; then
  VERILATOR_SCRIPT="verif/regress/install-verilator.sh"
elif [ -f "ci/install-verilator.sh" ]; then
  VERILATOR_SCRIPT="ci/install-verilator.sh"
fi

VERILATOR_HASH=""
if [ -n "$VERILATOR_SCRIPT" ]; then
  VERILATOR_HASH="$(sed -n 's/.*VERILATOR_HASH="\([^"]*\)".*/\1/p' "$VERILATOR_SCRIPT" | head -n 1)"
fi

VERILATOR_PREFIX=""
if [ -n "$VERILATOR_HASH" ] && [ -d "/tools/verilator-$VERILATOR_HASH" ]; then
  VERILATOR_PREFIX="/tools/verilator-$VERILATOR_HASH"
elif [ -d "/tools/verilator" ]; then
  VERILATOR_PREFIX="/tools/verilator"
fi

if [ -n "$VERILATOR_PREFIX" ] && [ -d "$VERILATOR_PREFIX/bin" ]; then
  export PATH="$VERILATOR_PREFIX/bin:$PATH"
  if [ -d "$VERILATOR_PREFIX/share/verilator" ]; then
    export VERILATOR_ROOT="$VERILATOR_PREFIX/share/verilator"
  else
    export VERILATOR_ROOT="$VERILATOR_PREFIX"
  fi
fi

# The xPack wrapper in this image mis-resolves absolute VERILATOR_BIN values.
# Use the real binary directly when available and point VERILATOR_ROOT at the
# data directory so generated makefiles can resolve helper scripts correctly.
unset VERILATOR_BIN

VERILATOR_CMD=""
for candidate in \
  "$VERILATOR_PREFIX/bin/verilator_bin" \
  "$VERILATOR_PREFIX/bin/verilator" \
  "/tools/verilator/bin/verilator_bin" \
  "/tools/verilator/bin/verilator" \
  "$(command -v verilator_bin 2>/dev/null)" \
  "$(command -v verilator 2>/dev/null)"; do
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    VERILATOR_CMD="$candidate"
    break
  fi
done

if [ -z "$VERILATOR_CMD" ]; then
  echo "ERROR: unable to locate a runnable Verilator binary" >"$BUILD_LOG"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi

cat > "$TB_DIR/tb.sv" <<'EOF'
`include "core/include/config_pkg.sv"
`include "core/include/cv64a60ax_config_pkg.sv"
`include "core/include/build_config_pkg.sv"
`include "verif/core-v-verif/lib/uvm_agents/uvma_axi5/src/uvma_axi_macros.sv"

module tb_top;
  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(cva6_config_pkg::cva6_cfg);

  task automatic expect_equal_int(string what, int expected, int got);
    if (expected != got) begin
      $display("CHECK_FAIL %s expected=%0d got=%0d", what, expected, got);
      $fatal(1, "Mismatch for %s", what);
    end
  endtask

  task automatic expect_exec_region(string what, logic [63:0] addr);
    if (!config_pkg::is_inside_execute_regions(CVA6Cfg, addr)) begin
      $display("CHECK_FAIL %s addr=0x%016h", what, addr);
      $fatal(1, "Address outside execute regions: %s", what);
    end
  endtask

  initial begin
    expect_equal_int("axi_addr_width", CVA6Cfg.AxiAddrWidth, `UVMA_AXI_ADDR_MAX_WIDTH);
    expect_equal_int("axi_data_width", CVA6Cfg.AxiDataWidth, `UVMA_AXI_DATA_MAX_WIDTH);
    expect_equal_int("axi_user_width", CVA6Cfg.AxiUserWidth, `UVMA_AXI_USER_MAX_WIDTH);
    expect_equal_int("axi_id_width", CVA6Cfg.AxiIdWidth, `UVMA_AXI_ID_MAX_WIDTH);

    expect_exec_region("dram_hi", 64'h1_0000_0000);
    expect_exec_region("bootrom", 64'h8000_0000);
    expect_exec_region("debug", 64'h300_0000);
    expect_exec_region("zero", 64'h0);
    expect_exec_region("dram_lo", 64'h2000_0000);
    expect_exec_region("dram_top", 64'h8_0000_0000);

    $display("TB_PASS");
    $finish(0);
  end
endmodule
EOF

set +e
"$VERILATOR_CMD" --binary -sv -Wno-WIDTHTRUNC --top-module tb_top -Mdir "$TB_DIR/obj_dir" "$TB_DIR/tb.sv" >"$BUILD_LOG" 2>&1
build_rc=$?

if [ "$build_rc" -eq 0 ]; then
  "$TB_DIR/obj_dir/Vtb_top" >"$RUN_LOG" 2>&1
  run_rc=$?
else
  run_rc=$build_rc
fi
set -e

if [ -f "$BUILD_LOG" ]; then
  cat "$BUILD_LOG"
fi
if [ -f "$RUN_LOG" ]; then
  cat "$RUN_LOG"
fi

echo "HWE_BENCH_RESULTS_START"
if [ "$build_rc" -eq 0 ] && [ "$run_rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ "$build_rc" -ne 0 ]; then
  exit "$build_rc"
fi
exit "$run_rc"
