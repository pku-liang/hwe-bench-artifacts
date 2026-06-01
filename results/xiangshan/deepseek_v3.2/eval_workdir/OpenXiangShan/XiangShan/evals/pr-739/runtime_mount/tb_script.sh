#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export MILL_VERSION=0.7.4
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64

write_repro_sources() {
  mkdir -p build/pr739 src/test/scala/pr739

  cat > src/test/scala/pr739/Pr739HoldReadRepro.scala <<'EOF'
package pr739

import chisel3._
import chisel3.util._
import chisel3.stage.ChiselGeneratorAnnotation
import top.{Parameters => XSParameters, XiangShanStage}
import xiangshan.cache.{L1plusCacheMetadataArray, L1plusCacheMetadata}

class Pr739HoldReadReproTop extends Module {
  override def desiredName: String = "Pr739HoldReadReproTop"

  val io = IO(new Bundle {
    val done = Output(Bool())
    val failed = Output(Bool())
  })

  val dut = Module(new L1plusCacheMetadataArray)

  val targetSet = 3.U(dut.idxBits.W)
  val targetTag = "h155".U(dut.tagBits.W)
  val targetWay = 1.U(dut.nWays.W)

  val sWrite :: sRead :: sPrime :: sHold :: sDone :: Nil = Enum(5)
  val state = RegInit(sWrite)
  val holdCycles = RegInit(0.U(4.W))
  val failedReg = RegInit(false.B)
  val doneReg = RegInit(false.B)

  dut.io.flush := false.B
  dut.io.write.valid := false.B
  dut.io.write.bits := 0.U.asTypeOf(dut.io.write.bits)
  dut.io.read.valid := false.B
  dut.io.read.bits := 0.U.asTypeOf(dut.io.read.bits)

  dut.io.write.bits.tagIdx := targetSet
  dut.io.write.bits.validIdx := targetSet
  dut.io.write.bits.way_en := targetWay
  dut.io.write.bits.tag := targetTag
  dut.io.write.bits.data := L1plusCacheMetadata(targetTag, true.B, false.B)

  dut.io.read.bits.tagIdx := targetSet
  dut.io.read.bits.validIdx := targetSet
  dut.io.read.bits.way_en := targetWay
  dut.io.read.bits.tag := targetTag

  switch(state) {
    is(sWrite) {
      dut.io.write.valid := true.B
      when(dut.io.write.ready) {
        state := sRead
      }
    }
    is(sRead) {
      dut.io.read.valid := true.B
      when(dut.io.read.ready) {
        state := sPrime
      }
    }
    is(sPrime) {
      when(!dut.io.resp(0).valid || dut.io.resp(0).error || dut.io.resp(0).tag =/= targetTag) {
        failedReg := true.B
      }
      state := sHold
    }
    is(sHold) {
      when(!dut.io.resp(0).valid || dut.io.resp(0).error || dut.io.resp(0).tag =/= targetTag) {
        failedReg := true.B
      }
      holdCycles := holdCycles + 1.U
      when(holdCycles === 7.U) {
        doneReg := true.B
        state := sDone
      }
    }
    is(sDone) {
      doneReg := true.B
    }
  }

  io.done := doneReg
  io.failed := failedReg
}

object Pr739Main extends App {
  XSParameters.set(XSParameters.debugParameters)
  XiangShanStage.execute(args, Seq(ChiselGeneratorAnnotation(() => new Pr739HoldReadReproTop)))
}
EOF

  cat > build/pr739/pr739_main.cpp <<'EOF'
#include "VPr739HoldReadReproTop.h"
#include "verilated.h"

static void tick(VPr739HoldReadReproTop* top) {
  top->clock = 0;
  top->eval();
  top->clock = 1;
  top->eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  VPr739HoldReadReproTop top;
  top.reset = 1;
  for (int i = 0; i < 5; ++i) {
    tick(&top);
  }
  top.reset = 0;
  for (int cycle = 0; cycle < 50; ++cycle) {
    tick(&top);
    if (top.io_failed) {
      VL_PRINTF("failed at cycle %d\n", cycle);
      top.final();
      return 1;
    }
    if (top.io_done) {
      VL_PRINTF("passed at cycle %d\n", cycle);
      top.final();
      return 0;
    }
  }
  VL_PRINTF("timeout\n");
  top.final();
  return 2;
}
EOF
}

run_repro() {
  local test_name="l1pluscache_metadata_hold_read"

  write_repro_sources
  rm -rf build/pr739/obj_dir build/pr739/pr739_sim

  if MILL_VERSION="$MILL_VERSION" JAVA_HOME="$JAVA_HOME" /usr/local/bin/mill -i XiangShan.test.runMain \
      pr739.Pr739Main \
      -X verilog \
      -td build/pr739 \
      --full-stacktrace \
      --output-file Pr739HoldReadReproTop.v \
      --infer-rw \
      --repl-seq-mem \
      -c:pr739.Pr739Main:-o:build/pr739/Pr739HoldReadReproTop.conf && \
    ./scripts/vlsi_mem_gen build/pr739/Pr739HoldReadReproTop.conf --output_file build/pr739/Pr739HoldReadReproTop.sram.v && \
    VERILATOR_ROOT=/tools/v4.210/share/verilator /tools/v4.210/bin/verilator_bin --cc --exe --build \
      --top-module Pr739HoldReadReproTop \
      +define+RANDOMIZE_GARBAGE_ASSIGN \
      +define+RANDOMIZE_DELAY=0 \
      +define+RANDOMIZE_REG_INIT \
      +define+RANDOMIZE_MEM_INIT \
      -Wno-STMTDLY -Wno-WIDTH \
      --assert \
      --Mdir /home/xiangshan/build/pr739/obj_dir \
      -o /home/xiangshan/build/pr739/pr739_sim \
      /home/xiangshan/build/pr739/Pr739HoldReadReproTop.v \
      /home/xiangshan/build/pr739/Pr739HoldReadReproTop.sram.v \
      /home/xiangshan/build/pr739/pr739_main.cpp && \
    /home/xiangshan/build/pr739/pr739_sim
  then
    echo "TEST: ${test_name} ... PASS"
    return 0
  else
    local rc=$?
    echo "TEST: ${test_name} ... FAIL"
    return "$rc"
  fi
}

status=0
echo "HWE_BENCH_RESULTS_START"
if run_repro; then
  status=0
else
  status=$?
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
