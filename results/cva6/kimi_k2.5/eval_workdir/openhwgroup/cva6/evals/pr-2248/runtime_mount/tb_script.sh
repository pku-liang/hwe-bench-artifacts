#!/bin/bash
set -u

cd /home/cva6

if [[ -f /etc/cva6_tools_path.sh ]]; then
  # Load tool paths prepared by the harness image.
  source /etc/cva6_tools_path.sh
fi
unset VERILATOR_BIN || true
export VERILATOR_ROOT=/tools/verilator/share/verilator

export NUM_JOBS="${NUM_JOBS:-4}"

TB_DIR=/home/cva6/.tb_cv64a6_mmu_nrpmpentries
TB_SRC="$TB_DIR/tb.sv"
BUILD_LOG="$TB_DIR/build.log"
RUN_LOG="$TB_DIR/run.log"
OBJ_DIR="$TB_DIR/obj_dir"
TEST_NAME=cv64a6_mmu_nrpmpentries_check

VERILATOR_EXE=/tools/verilator/bin/verilator_bin
if [[ ! -x "$VERILATOR_EXE" ]]; then
  VERILATOR_EXE="$(command -v verilator_bin 2>/dev/null || true)"
fi

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_SRC" <<'EOF'
module tb;
  localparam config_pkg::cva6_cfg_t CFG = build_config_pkg::build_config(cva6_config_pkg::cva6_cfg);
  localparam int unsigned EXPECTED_NRPMPENTRIES = 16;

  initial begin
    if (CFG.NrPMPEntries != EXPECTED_NRPMPENTRIES) begin
      $fatal(1, "Expected cv64a6_mmu NrPMPEntries=%0d, got %0d",
             EXPECTED_NRPMPENTRIES, CFG.NrPMPEntries);
    end
    config_pkg::check_cfg(CFG);
    $display("cfg_ok NrPMPEntries=%0d", CFG.NrPMPEntries);
    $finish;
  end
endmodule
EOF

build_rc=0
run_rc=0

set +e
if [[ -x "$VERILATOR_EXE" ]]; then
  "$VERILATOR_EXE" -j "$NUM_JOBS" --assert -UVERILATOR --binary --top-module tb \
    --Mdir "$OBJ_DIR" \
    -Wno-fatal \
    -Wno-DECLFILENAME \
    -Wno-WIDTHTRUNC \
    -Wno-UNUSEDPARAM \
    -Wno-UNUSEDSIGNAL \
    core/include/config_pkg.sv \
    core/include/cv64a6_mmu_config_pkg.sv \
    core/include/riscv_pkg.sv \
    core/include/ariane_pkg.sv \
    core/include/build_config_pkg.sv \
    "$TB_SRC" \
    >"$BUILD_LOG" 2>&1
  build_rc=$?
else
  printf 'Verilator executable not found\n' >"$BUILD_LOG"
  build_rc=127
fi

if [[ $build_rc -eq 0 ]]; then
  "$OBJ_DIR/Vtb" >"$RUN_LOG" 2>&1
  run_rc=$?
fi
set -e

rc=$build_rc
if [[ $build_rc -eq 0 ]]; then
  rc=$run_rc
fi

if [[ $build_rc -ne 0 ]]; then
  echo "[build log]"
  tail -n 80 "$BUILD_LOG"
elif [[ -f "$RUN_LOG" ]]; then
  cat "$RUN_LOG"
fi

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
