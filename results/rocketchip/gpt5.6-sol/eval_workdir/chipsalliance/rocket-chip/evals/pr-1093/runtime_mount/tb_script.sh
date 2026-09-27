#!/bin/bash
set -u

cd /home/rocket-chip

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV="${RISCV:-/tools/riscv}"
export RISCV_HOME="${RISCV_HOME:-$RISCV}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"

mkdir -p /home/rocket-chip/.tbgen

cat > /home/rocket-chip/src/main/scala/unittest/BusErrorUnitRV32Check.scala <<'EOF'
// Temporary benchmark reproducer for PR #1093.

package freechips.rocketchip.unittest

import Chisel._
import freechips.rocketchip.config.{Config, Parameters}
import freechips.rocketchip.diplomacy._
import freechips.rocketchip.interrupts._
import freechips.rocketchip.rocket.{BusErrorUnit, BusErrorUnitParams, BusErrors}
import freechips.rocketchip.tile.XLen
import freechips.rocketchip.tilelink._

class WideBusErrors extends Bundle with BusErrors {
  val error = Valid(UInt(width = 34))
  def toErrorList = List(None, Some(error))
}

class BusErrorUnitRV32Harness(implicit p: Parameters) extends LazyModule {
  val beu = LazyModule(new BusErrorUnit(new WideBusErrors, BusErrorUnitParams(0x1000)))
  val pusher = LazyModule(new TLPatternPusher("beu-pattern", Seq(ReadPattern(0x1000, 2))))
  val sink = IntSinkNode(IntSinkPortSimple())

  sink := beu.intNode
  beu.node := pusher.node

  lazy val module = new LazyModuleImp(this) {
    pusher.module.io.run := Bool(false)
    beu.module.io.errors.error.valid := Bool(false)
    beu.module.io.errors.error.bits := UInt(0)
  }
}

object BusErrorUnitRV32Check extends App {
  implicit val p: Parameters = Parameters.root(new Config((site, here, up) => {
    case XLen => 32
  }).toInstance)

  Driver.elaborate(() => LazyModule(new BusErrorUnitRV32Harness).module)
  println("RV32 BusErrorUnit elaboration with a wider error value succeeded")
}
EOF

log_file=/home/rocket-chip/.tbgen/bus_error_unit_rv32.log

set +e
timeout 1200s "$JAVA_HOME/bin/java" \
  -Dfile.encoding=UTF-8 \
  -Dsbt.log.noformat=true \
  -Xms1024m \
  -Xmx2048m \
  -Xss8M \
  -XX:MaxPermSize=256M \
  -jar /home/rocket-chip/sbt-launch.jar \
  "run-main freechips.rocketchip.unittest.BusErrorUnitRV32Check" >"$log_file" 2>&1
status=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: bus_error_unit_rv32_elaboration ... PASS"
else
  echo "TEST: bus_error_unit_rv32_elaboration ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

cat "$log_file"

exit "$status"
