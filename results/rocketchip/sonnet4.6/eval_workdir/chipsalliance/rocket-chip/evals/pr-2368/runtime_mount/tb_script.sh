#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/verilator/bin:/tools/riscv/bin:/opt/sbt-current/bin:$PATH"
export COURSIER_CACHE=/tools/coursier
export SBT_BOOT_DIR=/tools/sbt/boot
export SBT_GLOBAL_BASE=/tools/sbt/global
export SBT_IVY_HOME=/tools/sbt/ivy

mkdir -p /home/rocket-chip/.tb_asyncvalidsync_mixed_reset
mkdir -p /home/rocket-chip/src/main/scala/util

cat > /home/rocket-chip/src/main/scala/util/AsyncValidSyncMixedResetRepro.scala <<'EOF'
package freechips.rocketchip.util

import chisel3._

class AsyncValidSyncMixedResetHarness extends RawModule {
  val clock = IO(Input(Clock()))
  val asyncReset = IO(Input(AsyncReset()))
  val observed = IO(Output(Bool()))

  // Keep the parent scope on a plain Bool reset while explicitly driving the
  // synchronizer with an AsyncReset. This is the mixed-reset case fixed by PR #2368.
  withClockAndReset(clock, false.B) {
    val sync = Module(new AsyncValidSync(3, "mixed_reset_probe"))
    sync.clock := clock
    sync.reset := asyncReset
    sync.io.in := true.B
    observed := sync.io.out
  }
}

object AsyncValidSyncMixedResetRepro extends App {
  chisel3.Driver.execute(
    Array("--target-dir", "/home/rocket-chip/.tb_asyncvalidsync_mixed_reset"),
    () => new AsyncValidSyncMixedResetHarness
  )
}
EOF

status=0

echo "HWE_BENCH_RESULTS_START"
if timeout 1200 sbt -Dsbt.log.noformat=true "runMain freechips.rocketchip.util.AsyncValidSyncMixedResetRepro"; then
  echo "TEST: asyncvalidsync-mixed-reset-elaboration ... PASS"
else
  status=$?
  echo "TEST: asyncvalidsync-mixed-reset-elaboration ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
