#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv

write_scala_reproducer() {
  mkdir -p src/main/scala/unittest
  cat > src/main/scala/unittest/CSRTVecPessimism.scala <<'EOF'
package freechips.rocketchip.unittest

import Chisel._
import chisel3.internal.sourceinfo.UnlocatableSourceInfo
import freechips.rocketchip.config._
import freechips.rocketchip.diplomacy.{AddressSet, RegionType, TransferSizes}
import freechips.rocketchip.rocket._
import freechips.rocketchip.subsystem._
import freechips.rocketchip.tile._
import freechips.rocketchip.tilelink._

class CSRTVecPessimismTop(implicit val p: Parameters) extends Module {
  val io = new Bundle {
    val aligned = Bool(OUTPUT)
  }

  val csr = Module(new CSRFile)
  val zeroInterrupts = Wire(new CoreInterrupts)
  zeroInterrupts.debug := Bool(false)
  zeroInterrupts.mtip := Bool(false)
  zeroInterrupts.msip := Bool(false)
  zeroInterrupts.meip := Bool(false)
  zeroInterrupts.lip.foreach(_ := Bool(false))
  if (p(TileKey).core.useVM) {
    zeroInterrupts.seip.foreach(_ := Bool(false))
  }
  if (p(TileKey).beuAddr.isDefined) {
    zeroInterrupts.buserror.foreach(_ := Bool(false))
  }

  csr.io.ungated_clock := clock
  csr.io.interrupts := zeroInterrupts
  csr.io.hartid := UInt(0)
  csr.io.rw.addr := UInt(0)
  csr.io.rw.cmd := CSR.N
  csr.io.rw.wdata := UInt(0)
  csr.io.decode.foreach(_.csr := UInt(0))
  csr.io.exception := Bool(false)
  csr.io.retire := UInt(0)
  csr.io.cause := UInt(0)
  csr.io.pc := UInt(0)
  csr.io.tval := UInt(0)
  csr.io.fcsr_flags.valid := Bool(false)
  csr.io.fcsr_flags.bits := Bits(0, width = FPConstants.FLAGS_SZ)
  csr.io.rocc_interrupt := Bool(false)
  csr.io.inst.foreach(_ := UInt(0))

  val started = Reg(init = Bool(false))
  when (!started) {
    started := Bool(true)
  }
  when (started) {
    csr.io.exception := Bool(true)
    assert(csr.io.evec(1, 0) === UInt(0), "tvec must be aligned even before the first CSR write")
  }

  io.aligned := csr.io.evec(1, 0) === UInt(0)
}

class WithCSRTVecPessimism extends Config((site, here, up) => {
  case MaxHartIdBits => 1
  case TileKey => RocketTileParams(
    core = RocketCoreParams(
      useVM = false,
      useUser = false,
      useDebug = false,
      useAtomics = false,
      misaWritable = false,
      haveBasicCounters = false,
      nPerfCounters = 0,
      mulDiv = None,
      fpu = None,
      mtvecInit = None),
    btb = None,
    dcache = Some(DCacheParams(
      rowBits = site(SystemBusKey).beatBits,
      nMSHRs = 0,
      blockBytes = site(CacheBlockBytes))),
    icache = Some(ICacheParams(
      rowBits = site(SystemBusKey).beatBits,
      blockBytes = site(CacheBlockBytes))))
})

class CSRTVecPessimismConfig extends Config(new WithCSRTVecPessimism ++ new BaseSubsystemConfig)

object CSRTVecPessimismEmitter {
  def main(args: Array[String]): Unit = {
    require(args.length == 1, "usage: CSRTVecPessimismEmitter <target-dir>")
    val base = (new CSRTVecPessimismConfig).toInstance
    implicit val p: Parameters = base.alterPartial {
      case SharedMemoryTLEdge => new TLEdgeOut(
        client = TLClientPortParameters(Seq(TLClientParameters(name = "csr-tvec-pessimism"))),
        manager = TLManagerPortParameters(
          managers = Seq(TLManagerParameters(
            address = Seq(AddressSet(0, ((BigInt(1) << 32) - 1))),
            regionType = RegionType.UNCACHED,
            supportsGet = TransferSizes(1, base(SystemBusKey).beatBytes),
            supportsPutFull = TransferSizes(1, base(SystemBusKey).beatBytes),
            supportsPutPartial = TransferSizes(1, base(SystemBusKey).beatBytes),
            supportsHint = TransferSizes(1, base(SystemBusKey).beatBytes))),
          beatBytes = base(SystemBusKey).beatBytes),
        params = base,
        sourceInfo = UnlocatableSourceInfo)
    }
    chisel3.Driver.execute(Array("--target-dir", args(0), "--compiler", "verilog"), () => new CSRTVecPessimismTop)
  }
}
EOF
}

write_firrtl_plugins() {
  mkdir -p firrtl/project
  cat > firrtl/project/plugins.sbt <<'EOF'
resolvers += Classpaths.sbtPluginReleases
resolvers += "jgit-repo" at "https://download.eclipse.org/jgit/maven"

addSbtPlugin("com.typesafe.sbt" % "sbt-ghpages" % "0.6.2")
addSbtPlugin("com.typesafe.sbt" % "sbt-site" % "1.3.1")
addSbtPlugin("com.eed3si9n" % "sbt-buildinfo" % "0.7.0")
addSbtPlugin("com.eed3si9n" % "sbt-unidoc" % "0.4.1")
addSbtPlugin("org.scoverage" % "sbt-scoverage" % "1.5.1")
addSbtPlugin("com.eed3si9n" % "sbt-assembly" % "0.14.6")
addSbtPlugin("com.simplytyped" % "sbt-antlr4" % "0.8.1")
addSbtPlugin("com.github.gseitz" % "sbt-protobuf" % "0.6.3")

libraryDependencies += "com.github.os72" % "protoc-jar" % "3.5.1.1"

resolvers += Resolver.mavenCentral
resolvers += Resolver.sonatypeRepo("releases")
EOF
}

ensure_firrtl() {
  if [ ! -f firrtl/utils/bin/firrtl.jar ]; then
    write_firrtl_plugins
    (
      cd firrtl
      sbt -Dsbt.log.noformat=true assembly
    )
  fi

  mkdir -p lib chisel3/lib
  cp -f firrtl/utils/bin/firrtl.jar lib/firrtl.jar
  cp -f firrtl/utils/bin/firrtl.jar chisel3/lib/firrtl.jar
}

write_cpp_harness() {
  mkdir -p generated-csr
  cat > generated-csr/csr_tvec_tb.cpp <<'EOF'
#include "VCSRTVecPessimismTop.h"
#include "verilated.h"
#include <cstdlib>

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  int seed = argc > 1 ? std::atoi(argv[1]) : 1;
  Verilated::randSeed(seed);
  Verilated::randReset(2);

  VCSRTVecPessimismTop top;
  top.reset = 1;
  top.clock = 0;

  for (int cycle = 0; cycle < 6 && !Verilated::gotFinish(); ++cycle) {
    top.clock = 0;
    top.eval();
    top.clock = 1;
    top.eval();
    if (cycle == 0) {
      top.reset = 0;
    }
  }

  top.final();
  return Verilated::gotFinish() ? 1 : 0;
}
EOF
}

run_reproducer() {
  write_scala_reproducer
  ensure_firrtl

  rm -rf generated-csr
  sbt -Dsbt.log.noformat=true ++2.12.4 "runMain freechips.rocketchip.unittest.CSRTVecPessimismEmitter /home/rocket-chip/generated-csr"

  write_cpp_harness

  (
    cd generated-csr
    rm -rf obj_dir
    mkdir -p logs
    /tools/verilator/bin/verilator --cc --exe --assert --top-module CSRTVecPessimismTop \
      +define+PRINTF_COND=1 +define+STOP_COND=1 +define+RANDOMIZE_REG_INIT \
      -O3 csr_tvec_tb.cpp CSRTVecPessimismTop.v

    cd obj_dir
    g++ -std=gnu++14 -Os -I. \
      -I/tools/verilator/share/verilator/include \
      -I/tools/verilator/share/verilator/include/vltstd \
      ../csr_tvec_tb.cpp \
      /tools/verilator/share/verilator/include/verilated.cpp \
      VCSRTVecPessimismTop.cpp \
      VCSRTVecPessimismTop___024root.cpp \
      VCSRTVecPessimismTop___024root__Slow.cpp \
      VCSRTVecPessimismTop__Syms.cpp \
      -o ../csr_tvec_tb_bin
  )

  for seed in 1 2 3 4 5 6 7 8; do
    local log_file="generated-csr/logs/seed-${seed}.log"
    if ! ./generated-csr/csr_tvec_tb_bin "$seed" >"$log_file" 2>&1; then
      cat "$log_file"
      return 1
    fi
  done
}

runner="$(
  declare -f write_scala_reproducer
  declare -f write_firrtl_plugins
  declare -f ensure_firrtl
  declare -f write_cpp_harness
  declare -f run_reproducer
  printf 'run_reproducer\n'
)"

status=0

echo "HWE_BENCH_RESULTS_START"
if timeout 1200 bash -lc "$runner"; then
  echo "TEST: csr-tvec-uninitialized-alignment ... PASS"
else
  status=$?
  echo "TEST: csr-tvec-uninitialized-alignment ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
