#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:/tools/riscv/bin:$PATH"

LOG_DIR=/home/rocket-chip/hwe_bench_logs
SMOKE_SRC=src/main/scala/unittest/DevNullApiSmoke.scala
COMPILE_LOG="$LOG_DIR/devnull_api_smoke_compile.log"

mkdir -p "$LOG_DIR" lib src/main/scala/unittest
cp -f firrtl/utils/bin/firrtl.jar lib/firrtl.jar

cat > "$SMOKE_SRC" <<'EOF'
package freechips.rocketchip.unittest

import freechips.rocketchip.config.Parameters
import freechips.rocketchip.devices.tilelink.{DevNullParams, TLDeadlock, TLError, TLZero}
import freechips.rocketchip.diplomacy.AddressSet

object DevNullApiSmoke {
  def build(implicit p: Parameters): Unit = {
    val params = DevNullParams(List(AddressSet(0x0, 0xff)), maxAtomic = 4, maxTransfer = 64)
    val error = new TLError(params)
    val deadlock = new TLDeadlock(params)
    val zero = new TLZero(AddressSet(0x100, 0xff))
    val _ = Seq(error, deadlock, zero)
  }
}
EOF

compile_status=0
sbt ++2.12.4 "compile" >"$COMPILE_LOG" 2>&1 || compile_status=$?

echo "HWE_BENCH_RESULTS_START"
if [[ $compile_status -eq 0 ]]; then
  echo "TEST: devnull_api_smoke_compile ... PASS"
else
  echo "TEST: devnull_api_smoke_compile ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [[ $compile_status -ne 0 ]]; then
  cat "$COMPILE_LOG"
  exit $compile_status
fi
