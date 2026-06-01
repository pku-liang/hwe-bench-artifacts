#!/bin/bash
set -uo pipefail

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV="${RISCV:-/tools/riscv}"
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"

cd /home/rocket-chip

TEST_NAME="rocc_example_elaboration"
OUT_DIR=/home/rocket-chip/.tbgen-out
FIR_FILE="$OUT_DIR/rocketchip.RoccExampleConfig.fir"
SBT_CMD="run-main rocketchip.Generator $OUT_DIR rocketchip TestHarness rocketchip RoccExampleConfig"

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

timeout 1200 java -Dsbt.log.noformat=true -Xmx2G -Xss8M -jar sbt-launch.jar "$SBT_CMD"
cmd_status=$?

echo "HWE_BENCH_RESULTS_START"

if [ "$cmd_status" -ne 0 ]; then
  echo "TEST: $TEST_NAME ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi

if [ ! -f "$FIR_FILE" ]; then
  echo "TEST: $TEST_NAME ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi

if grep -q 'inst roccs_0 of AccumulatorExample' "$FIR_FILE" \
  && grep -q 'inst roccs_1 of TranslatorExample' "$FIR_FILE" \
  && grep -q 'inst roccs_2 of CharacterCountExample' "$FIR_FILE"; then
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: $TEST_NAME ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
