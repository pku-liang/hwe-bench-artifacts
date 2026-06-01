#!/bin/bash
set -uo pipefail

cd /home/rocket-chip

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV_HOME="${RISCV_HOME:-${RISCV:-/tools/riscv}}"

VERILATOR_COMPAT_ROOT=/home/rocket-chip/.verilator_hwe
mkdir -p "$VERILATOR_COMPAT_ROOT/bin"
ln -sf /tools/verilator/bin/verilator "$VERILATOR_COMPAT_ROOT/bin/verilator"
ln -sf /tools/verilator/bin/verilator_bin "$VERILATOR_COMPAT_ROOT/bin/verilator_bin"
ln -sf /tools/verilator/bin/verilator_bin "$VERILATOR_COMPAT_ROOT/verilator_bin"
ln -sf /tools/verilator/share/verilator/bin/verilator_includer "$VERILATOR_COMPAT_ROOT/bin/verilator_includer"
ln -sf /tools/verilator/share/verilator/include "$VERILATOR_COMPAT_ROOT/include"
export VERILATOR_ROOT="$VERILATOR_COMPAT_ROOT"
export PATH="$VERILATOR_ROOT/bin:/tools/verilator/bin:$PATH"

mkdir -p src/main/scala/hwebench
cat > src/main/scala/hwebench/HastiSingleSlaveReadyCheck.scala <<'EOF'
package hwebench

import Chisel._
import chisel3.testers.{BasicTester, TesterDriver}
import config._
import junctions._
import junctions.HastiConstants._

class HastiSingleSlaveReadyTester extends BasicTester {
  implicit val p: Parameters = Parameters.root(new Config((site, here, up) => {
    case HastiId => "repro"
    case HastiKey("repro") => HastiParameters(dataBits = 32, addrBits = 32)
  }))

  val dut = Module(new HastiXbar(2, Seq((_: UInt) => Bool(true))))

  private def driveMaster(m: HastiMasterIO, addr: Int): Unit = {
    m.htrans := HTRANS_NONSEQ
    m.hmastlock := Bool(false)
    m.haddr := UInt(addr, width = 32)
    m.hwrite := Bool(false)
    m.hburst := HBURST_SINGLE
    m.hsize := UInt(2, width = SZ_HSIZE)
    m.hprot := HPROT_DATA
    m.hwdata := Bits(0, width = 32)
  }

  driveMaster(dut.io.masters(0), 0x0)
  driveMaster(dut.io.masters(1), 0x4)

  dut.io.slaves(0).hrdata := Bits(0, width = 32)
  dut.io.slaves(0).hresp := HRESP_OKAY
  dut.io.slaves(0).hready := Bool(true)

  val cycle = Reg(init = UInt(0, width = 4))
  cycle := cycle + UInt(1)

  when (cycle === UInt(3)) {
    assert(dut.io.masters(0).hready, "Granted master should observe the slave ready signal")
    assert(!dut.io.masters(1).hready, "Ungranted master must stall behind the selected master")
    stop()
  }
}

object HastiSingleSlaveReadyCheck extends App {
  val ok = TesterDriver.execute(() => new HastiSingleSlaveReadyTester)
  if (!ok) sys.exit(1)
}
EOF

build_firrtl() {
  if [ ! -f firrtl/utils/bin/firrtl.jar ]; then
    (
      cd firrtl
      java -Dsbt.log.noformat=true -Xmx3G -Xss8M -jar /home/rocket-chip/sbt-launch.jar assembly
    )
  fi
  mkdir -p lib chisel3/lib
  cp -f firrtl/utils/bin/firrtl.jar lib/firrtl.jar
  cp -f firrtl/utils/bin/firrtl.jar chisel3/lib/firrtl.jar
}

run_reproducer() {
  java -Dsbt.log.noformat=true -Xmx3G -Xss8M -jar /home/rocket-chip/sbt-launch.jar "run-main hwebench.HastiSingleSlaveReadyCheck"
}

status=PASS
rc=0

if ! build_firrtl; then
  rc=$?
  status=FAIL
elif ! run_reproducer; then
  rc=$?
  status=FAIL
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: hasti-single-slave-ready ... $status"
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
