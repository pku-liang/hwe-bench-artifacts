#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV="${RISCV:-/tools/riscv}"
export RISCV_HOME="${RISCV_HOME:-$RISCV}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"

TEST_NAME="heterogeneous_hartid_elaboration"
TARGET_DIR="/home/rocket-chip/tbgen-pr2543"
LOG_FILE="$TARGET_DIR/sbt.log"
SBT_CMD="runMain freechips.rocketchip.system.Generator --target-dir $TARGET_DIR --name pr2543probe --top-module freechips.rocketchip.system.TestHarness --configs freechips.rocketchip.system.HeterogeneousTileExampleConfig"

rm -rf "$TARGET_DIR"
mkdir -p "$TARGET_DIR"

set +e
timeout 1200 sbt -batch -Dsbt.log.noformat=true "$SBT_CMD" >"$LOG_FILE" 2>&1
status=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ] && [ -s "$TARGET_DIR/pr2543probe.fir" ]; then
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: $TEST_NAME ... FAIL"
echo "HWE_BENCH_RESULTS_END"

if [ "$status" -eq 124 ]; then
  tail -n 40 "$LOG_FILE" >&2 || true
  echo "Elaboration timed out after 1200 seconds" >&2
  exit 124
fi

if [ "$status" -eq 0 ]; then
  tail -n 40 "$LOG_FILE" >&2 || true
  echo "Generator exited successfully but did not produce $TARGET_DIR/pr2543probe.fir" >&2
  exit 1
fi

tail -n 40 "$LOG_FILE" >&2 || true
exit "$status"
