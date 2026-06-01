#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

if [[ -f /etc/rocket_chip_tools_path.sh ]]; then
  # shellcheck disable=SC1091
  source /etc/rocket_chip_tools_path.sh
fi

export JAVA_HOME="${JAVA_HOME:-${JAVA8_HOME:-/usr/lib/jvm/java-8-openjdk-amd64}}"
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/verilator/bin:/tools/riscv/bin:/opt/sbt-current/bin:$PATH"
export RISCV="${RISCV:-/tools/riscv}"
export RISCV_HOME="${RISCV_HOME:-$RISCV}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export SBT_BOOT_DIR="${SBT_BOOT_DIR:-/tools/sbt/boot}"
export SBT_IVY_HOME="${SBT_IVY_HOME:-/tools/sbt/ivy}"

rm -rf /home/rocket-chip/.hwe-output
mkdir -p /home/rocket-chip/.hwe-output
mkdir -p src/main/scala/unittest

cat > src/main/scala/unittest/HWEAHBRepro.scala <<'EOF'
// Temporary reproducer for PR #485.
package unittest

import Chisel._
import config._
import diplomacy._
import rocketchip.BaseConfig
import uncore.ahb._
import uncore.tilelink2._

class HWEAHBFuzzRAM()(implicit p: Parameters) extends LazyModule {
  val fuzz  = LazyModule(new TLFuzzer(5000))
  val model = LazyModule(new TLRAMModel("HWEAHBFuzzRAM"))
  val xbar  = LazyModule(new TLXbar)
  val ram   = LazyModule(new AHBRAM(AddressSet(0x0, 0xfff)))

  model.node := fuzz.node
  xbar.node := model.node
  ram.node := TLToAHB()(xbar.node)

  lazy val module = new LazyModuleImp(this) with HasUnitTestIO {
    io.finished := fuzz.module.io.finished
  }
}

class HWEAHBFuzzRAMTest()(implicit p: Parameters) extends UnitTest(500000) {
  val dut = Module(LazyModule(new HWEAHBFuzzRAM).module)
  io.finished := dut.io.finished
}

class WithHWEAHBUnitTests extends Config(
  (pname, site, here) => pname match {
    case UnitTests => (q: Parameters) => {
      implicit val p = q
      Seq(Module(new HWEAHBFuzzRAMTest))
    }
    case _ => throw new CDEMatchError
  })

class HWEAHBUnitTestConfig extends Config(new WithHWEAHBUnitTests ++ new BaseConfig)
EOF

status=0
if [[ ! -f /tools/sbt/ivy/local/edu.berkeley.cs/firrtl_2.11/1.1-SNAPSHOT/jars/firrtl_2.11.jar ]]; then
  echo "[ERROR] Missing local firrtl publish from prepare step" >&2
  status=1
else
  set +e
  timeout 1200 "$JAVA_HOME/bin/java" \
    -Dsbt.log.noformat=true \
    -Dsbt.boot.directory="$SBT_BOOT_DIR" \
    -Dsbt.ivy.home="$SBT_IVY_HOME" \
    -jar ./sbt-launch.jar \
    "run-main unittest.Generator /home/rocket-chip/.hwe-output unittest TestHarness unittest HWEAHBUnitTestConfig"
  status=$?
  set -e
fi

echo "HWE_BENCH_RESULTS_START"
if [[ $status -eq 0 ]]; then
  echo "TEST: diplomatic_ahb_elaboration ... PASS"
else
  echo "TEST: diplomatic_ahb_elaboration ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
