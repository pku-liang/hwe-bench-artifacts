#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
export MILL_VERSION=0.6.0

TEST_NAME="issuequeue_redirect_flush"
STATUS=0
RESULT="FAIL"

rm -rf src/test/scala/hwebench build/hwebench out
mkdir -p src/test/scala/hwebench build/hwebench/generated

cat > src/test/scala/hwebench/IssueQueueRedirectFlushMain.scala <<'EOF'
package hwebench

import chisel3._
import chisel3.stage.ChiselGeneratorAnnotation
import xiangshan._
import xiangshan.backend.issue.IssueQueue

class IssueQueueRedirectFlushCheckTop extends Module {
  val io = IO(new Bundle {
    val cycle = Output(UInt(8.W))
    val deqValid = Output(Bool())
    val deqRoqIdx = Output(UInt(5.W))
  })

  val dut = Module(new IssueQueue(fuTypeInt = 1, wakeupCnt = 0, bypassCnt = 0, fixedDelay = 1))
  val cycle = RegInit(0.U(8.W))
  cycle := cycle + 1.U

  io.cycle := cycle
  io.deqValid := dut.io.deq.valid
  io.deqRoqIdx := dut.io.deq.bits.uop.roqIdx

  dut.io.redirect.valid := false.B
  dut.io.redirect.bits := 0.U.asTypeOf(new Redirect)

  dut.io.enqCtrl.valid := false.B
  dut.io.enqCtrl.bits := 0.U.asTypeOf(new MicroOp)
  dut.io.enqData.valid := true.B
  dut.io.enqData.bits := 0.U.asTypeOf(new ExuInput)
  dut.io.deq.ready := true.B

  when(cycle === 0.U) {
    dut.io.enqCtrl.valid := true.B
    dut.io.enqCtrl.bits.ctrl.src1Type := SrcType.imm
    dut.io.enqCtrl.bits.ctrl.src2Type := SrcType.imm
    dut.io.enqCtrl.bits.ctrl.src3Type := SrcType.imm
    dut.io.enqCtrl.bits.src1State := SrcState.rdy
    dut.io.enqCtrl.bits.src2State := SrcState.rdy
    dut.io.enqCtrl.bits.src3State := SrcState.rdy
    dut.io.enqCtrl.bits.roqIdx := 1.U
  }

  when(cycle === 1.U) {
    dut.io.enqCtrl.valid := true.B
    dut.io.enqCtrl.bits.ctrl.src1Type := SrcType.imm
    dut.io.enqCtrl.bits.ctrl.src2Type := SrcType.imm
    dut.io.enqCtrl.bits.ctrl.src3Type := SrcType.imm
    dut.io.enqCtrl.bits.src1State := SrcState.rdy
    dut.io.enqCtrl.bits.src2State := SrcState.rdy
    dut.io.enqCtrl.bits.src3State := SrcState.rdy
    dut.io.enqCtrl.bits.brMask := 1.U
    dut.io.enqCtrl.bits.roqIdx := 2.U
  }

  when(cycle === 2.U) {
    dut.io.redirect.valid := true.B
    dut.io.redirect.bits.brTag := 0.U
    dut.io.redirect.bits.isException := false.B
  }

  when(cycle === 3.U) {
    assert(!dut.io.deq.valid, "redirected instruction was still selected after flush")
  }
}

object IssueQueueRedirectFlushMain extends App {
  (new chisel3.stage.ChiselStage).execute(
    args,
    Seq(ChiselGeneratorAnnotation(() => new IssueQueueRedirectFlushCheckTop))
  )
}
EOF

cat > build/hwebench/issuequeue_tb.cpp <<'EOF'
#include "VIssueQueueRedirectFlushCheckTop.h"
#include "verilated.h"

static void tick(VIssueQueueRedirectFlushCheckTop* top) {
  top->clock = 0;
  top->eval();
  top->clock = 1;
  top->eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  VIssueQueueRedirectFlushCheckTop top;

  top.reset = 1;
  tick(&top);
  tick(&top);

  top.reset = 0;
  for (int i = 0; i < 6; ++i) {
    tick(&top);
  }

  top.final();
  return 0;
}
EOF

if mill -i chiselModule.test.runMain hwebench.IssueQueueRedirectFlushMain \
    -X verilog \
    -td build/hwebench/generated \
    --output-file IssueQueueRedirectFlushCheckTop.v \
  && /tools/verilator-v4.210/bin/verilator \
    --cc \
    --exe \
    --assert \
    --top-module IssueQueueRedirectFlushCheckTop \
    -Mdir /home/xiangshan/build/hwebench/obj_dir \
    -o /home/xiangshan/build/hwebench/issuequeue_tb \
    /home/xiangshan/build/hwebench/generated/IssueQueueRedirectFlushCheckTop.v \
    /home/xiangshan/build/hwebench/issuequeue_tb.cpp \
  && (
    cd /home/xiangshan/build/hwebench/obj_dir \
      && rm -f VIssueQueueRedirectFlushCheckTop__ALL.cpp \
        VIssueQueueRedirectFlushCheckTop__ALL.o \
        VIssueQueueRedirectFlushCheckTop__ALL.a \
        VIssueQueueRedirectFlushCheckTop__ALL.verilator_deplist.tmp \
      && make -f VIssueQueueRedirectFlushCheckTop.mk VERILATOR_ROOT=/tools/v4.210/share/verilator
  ) \
  && /home/xiangshan/build/hwebench/issuequeue_tb
then
  RESULT="PASS"
  STATUS=0
else
  STATUS=$?
  RESULT="FAIL"
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: ${TEST_NAME} ... ${RESULT}"
echo "HWE_BENCH_RESULTS_END"

exit "${STATUS}"
