#!/bin/bash
set -u
set -o pipefail

cd /home/rocket-chip

setup_env() {
  export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
  export PATH="$JAVA_HOME/bin:/tools/verilator/bin:/tools/riscv/bin:$PATH"
  export RISCV=/tools/riscv

  mkdir -p /home/rocket-chip/.hwebench

  cat > /home/rocket-chip/.hwebench/repositories <<'EOF'
[repositories]
  local
  maven-central
  sbt-plugin-releases: https://repo.scala-sbt.org/scalasbt/sbt-plugin-releases/, [organization]/[module]/(scala_[scalaVersion]/)(sbt_[sbtVersion]/)[revision]/[type]s/[artifact](-[classifier]).[ext]
  sonatype-releases: https://oss.sonatype.org/content/repositories/releases
  sonatype-snapshots: https://oss.sonatype.org/content/repositories/snapshots
  typesafe-ivy-releases: https://repo.typesafe.com/typesafe/ivy-releases/, [organization]/[module]/[revision]/[type]s/[artifact].[ext]
  jgit-repo: https://repo.eclipse.org/content/repositories/jgit-releases/, [organization]/[module]/[revision]/[type]s/[artifact].[ext]
EOF

  mkdir -p /home/rocket-chip/.hwebench/verilator-root/bin
  ln -sfn /tools/verilator/include /home/rocket-chip/.hwebench/verilator-root/include
  ln -sfn /tools/verilator/bin/verilator_bin /home/rocket-chip/.hwebench/verilator-root/bin/verilator_bin
  ln -sfn /tools/verilator/share/verilator/bin/verilator_includer /home/rocket-chip/.hwebench/verilator-root/bin/verilator_includer
  export VERILATOR_ROOT=/home/rocket-chip/.hwebench/verilator-root

  SBT_MAKE='java -Dsbt.override.build.repos=true -Dsbt.repository.config=/home/rocket-chip/.hwebench/repositories -Xmx4G -Xss8M -jar /home/rocket-chip/sbt-launch.jar'
}

sbt_run() {
  java \
    -Dsbt.override.build.repos=true \
    -Dsbt.repository.config=/home/rocket-chip/.hwebench/repositories \
    -Xmx4G \
    -Xss8M \
    -jar /home/rocket-chip/sbt-launch.jar \
    "$@"
}

firrtl_run() {
  java \
    -Xmx2G \
    -Xss8M \
    -cp "/home/rocket-chip/firrtl/utils/bin/firrtl.jar:/home/rocket-chip/target/scala-2.12/classes:/home/rocket-chip/chisel3/target/scala-2.12/*" \
    firrtl.Driver \
    "$@"
}

write_test_sources() {
  cat > /home/rocket-chip/src/main/scala/amba/ahb/HWEBenchUserBitsSyncTest.scala <<'EOF'
// See LICENSE.SiFive for license details.

package freechips.rocketchip.amba.ahb

import Chisel._
import freechips.rocketchip.config.Parameters
import freechips.rocketchip.diplomacy._
import freechips.rocketchip.tilelink._
import freechips.rocketchip.unittest._

case object HWEBenchUserBits extends UserBits {
  val width = 8
}

class HWEBenchTLSource(txns: Int)(implicit p: Parameters) extends LazyModule {
  val node = TLClientNode(Seq(TLClientPortParameters(Seq(TLClientParameters(
    name = "HWEBenchTLSource",
    sourceId = IdRange(0, txns))))))

  lazy val module = new LazyModuleImp(this) {
    val io = IO(new Bundle {
      val finished = Bool(OUTPUT)
    })

    val (out, edge) = node.out(0)
    val sent = RegInit(UInt(0, width = log2Ceil(txns + 1)))
    val recv = RegInit(UInt(0, width = log2Ceil(txns + 1)))

    val done = sent === UInt(txns)
    val addr = Cat(UInt(0, width = 6), sent, UInt(0, width = 2))(7, 0)
    val data = Cat(UInt(0x55, width = 24), addr)
    val (legal, bits) = edge.Put(sent, addr, UInt(2), data)

    assert(legal)

    out.a.valid := !done
    out.a.bits := bits
    out.d.ready := Bool(true)
    out.b.ready := Bool(true)
    out.c.valid := Bool(false)
    out.e.valid := Bool(false)

    when (out.a.fire()) {
      sent := sent + UInt(1)
    }
    when (out.d.fire()) {
      recv := recv + UInt(1)
    }

    io.finished := recv === UInt(txns)
  }
}

class HWEBenchAHBSink(implicit p: Parameters) extends LazyModule {
  val node = AHBSlaveSinkNode(Seq(AHBSlavePortParameters(
    slaves = Seq(AHBSlaveParameters(
      address       = Seq(AddressSet(0x0, 0xff)),
      executable    = false,
      supportsRead  = TransferSizes(1, 4),
      supportsWrite = TransferSizes(1, 4))),
    beatBytes = 4)))

  lazy val module = new LazyModuleImp(this) {
    val (in, _) = node.in(0)
    val a_access = in.htrans === AHBParameters.TRANS_NONSEQ || in.htrans === AHBParameters.TRANS_SEQ
    val a_request = in.hready && in.hsel && a_access
    val stall = RegInit(Bool(false))

    when (stall) {
      stall := Bool(false)
    } .elsewhen (a_request) {
      stall := Bool(true)
    }

    in.hreadyout := !stall
    in.hresp := AHBParameters.RESP_OKAY
    in.hrdata := UInt(0)

    when (a_request) {
      assert(in.hauser.get === in.haddr(7, 0), "hauser must stay aligned with haddr")
    }
  }
}

class HWEBenchUserBitsSyncDUT(aFlow: Boolean, txns: Int)(implicit p: Parameters) extends LazyModule {
  val source = LazyModule(new HWEBenchTLSource(txns))
  val sink = LazyModule(new HWEBenchAHBSink)
  val arb = LazyModule(new AHBArbiter)

  sink.node := arb.node := TLToAHB(aFlow) := TLUserUser(HWEBenchUserBits, { case (a, _) => a.address(7, 0) }) := source.node

  lazy val module = new LazyModuleImp(this) with UnitTestModule {
    io.finished := source.module.io.finished
  }
}

class HWEBenchUserBitsSyncTest(aFlow: Boolean, txns: Int = 4, timeout: Int = 20000)(implicit p: Parameters) extends UnitTest(timeout) {
  val dut = Module(LazyModule(new HWEBenchUserBitsSyncDUT(aFlow, txns)).module)
  io.finished := dut.io.finished
  dut.io.start := Bool(true)
}
EOF

  cat > /home/rocket-chip/src/main/scala/unittest/HWEBenchUserBitsSyncConfig.scala <<'EOF'
// See LICENSE.SiFive for license details.

package freechips.rocketchip.unittest

import Chisel._
import freechips.rocketchip.amba.ahb.HWEBenchUserBitsSyncTest
import freechips.rocketchip.config.{Config, Parameters}
import freechips.rocketchip.subsystem.BaseSubsystemConfig

class WithHWEBenchUserBitsSyncTests extends Config((site, here, up) => {
  case UnitTests => (q: Parameters) => {
    implicit val p = q
    Seq(
      Module(new HWEBenchUserBitsSyncTest(true)),
      Module(new HWEBenchUserBitsSyncTest(false)))
  }
})

class HWEBenchUserBitsSyncTestConfig extends Config(new WithHWEBenchUserBitsSyncTests ++ new BaseSubsystemConfig)
EOF

  cat > /home/rocket-chip/.hwebench/testharness_main.cpp <<'EOF'
#include "VTestHarness.h"
#include "verilated.h"

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Verilated::assertOn(true);

  VTestHarness top;
  vluint64_t cycles = 0;
  top.clock = 0;
  top.reset = 1;

  while (!Verilated::gotFinish() && cycles < 200000) {
    if (cycles > 10) top.reset = 0;

    top.clock = 0;
    top.eval();
    if (Verilated::gotFinish()) break;

    top.clock = 1;
    top.eval();
    if (top.io_success) {
      top.final();
      return 0;
    }

    ++cycles;
  }

  top.final();
  if (cycles >= 200000) VL_PRINTF("timeout after %lu cycles\n", (unsigned long)cycles);
  return 1;
}
EOF
}

build_firrtl() {
  make -C /home/rocket-chip/firrtl SBT="$SBT_MAKE" root_dir=/home/rocket-chip/firrtl build-scala
  mkdir -p /home/rocket-chip/lib /home/rocket-chip/chisel3/lib
  cp -p /home/rocket-chip/firrtl/utils/bin/firrtl.jar /home/rocket-chip/lib
  cp -p /home/rocket-chip/firrtl/utils/bin/firrtl.jar /home/rocket-chip/chisel3/lib
}

generate_verilog() {
  rm -rf /home/rocket-chip/emulator/generated-src /home/rocket-chip/.hwebench/obj
  mkdir -p /home/rocket-chip/emulator/generated-src

  sbt_run "runMain freechips.rocketchip.unittest.Generator /home/rocket-chip/emulator/generated-src freechips.rocketchip.unittest TestHarness freechips.rocketchip.unittest HWEBenchUserBitsSyncTestConfig"

  firrtl_run \
    -i /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.fir \
    -o /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.v \
    -X verilog \
    --infer-rw TestHarness \
    --repl-seq-mem \
    -c:TestHarness:-o:/home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.conf \
    -faf /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.anno.json \
    -td /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig/

  (
    cd /home/rocket-chip/emulator/generated-src
    /home/rocket-chip/scripts/vlsi_mem_gen \
      /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.conf \
      > /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.behav_srams.v.tmp
    mv -f \
      /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.behav_srams.v.tmp \
      /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.behav_srams.v
  )
}

build_and_run_sim() {
  mkdir -p /home/rocket-chip/.hwebench/obj

  /tools/verilator/bin/verilator \
    --cc \
    --exe \
    --assert \
    --build \
    -j 2 \
    --top-module TestHarness \
    -Mdir /home/rocket-chip/.hwebench/obj \
    /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.v \
    /home/rocket-chip/emulator/generated-src/freechips.rocketchip.unittest.HWEBenchUserBitsSyncTestConfig.behav_srams.v \
    /home/rocket-chip/src/main/resources/vsrc/AsyncResetReg.v \
    /home/rocket-chip/src/main/resources/vsrc/ClockDivider2.v \
    /home/rocket-chip/src/main/resources/vsrc/ClockDivider3.v \
    /home/rocket-chip/src/main/resources/vsrc/EICG_wrapper.v \
    /home/rocket-chip/src/main/resources/vsrc/plusarg_reader.v \
    /home/rocket-chip/.hwebench/testharness_main.cpp

  /home/rocket-chip/.hwebench/obj/VTestHarness
}

run_case() {
  setup_env
  write_test_sources
  build_firrtl
  generate_verilog
  build_and_run_sim
}

echo "HWE_BENCH_RESULTS_START"
if run_case; then
  echo "TEST: ahb_userbits_sync ... PASS"
  rc=0
else
  echo "TEST: ahb_userbits_sync ... FAIL"
  rc=1
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
