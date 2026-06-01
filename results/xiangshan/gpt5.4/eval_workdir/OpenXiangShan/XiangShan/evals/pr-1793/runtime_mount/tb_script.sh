#!/bin/bash
set -uo pipefail

cd /home/xiangshan

TEST_NAME="loadunit_fast_wakeup_on_miss"
SCALA_DIR="/home/xiangshan/src/test/scala/hwebench"
SCALA_FILE="${SCALA_DIR}/LoadUnitFastWakeupMain.scala"
CPP_FILE="/home/xiangshan/tmp_LoadUnitFastWakeup_main.cpp"
BUILD_DIR="/home/xiangshan/build/hwe-loadunit-fastwakeup"
OBJ_DIR="/home/xiangshan/obj_dir"
TOP_NAME="LoadUnitFastWakeupHarness"

write_reproducer_sources() {
  mkdir -p "${SCALA_DIR}"

  cat > "${SCALA_FILE}" <<'EOF'
package hwebench

import chipsalliance.rocketchip.config.Parameters
import chisel3._
import chisel3.stage.ChiselStage
import top.MinimalConfig
import xiangshan._
import xiangshan.mem.LoadUnit

class LoadUnitFastWakeupHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val fastWakeupSeen = Output(Bool())
    val missSeen = Output(Bool())
  })

  val dut = Module(new LoadUnit)
  val cycle = RegInit(0.U(4.W))
  cycle := cycle + 1.U

  def zeroOf[T <: Data](target: T): T = 0.U.asTypeOf(chiselTypeOf(target))

  def setUIntLike(target: Data, value: UInt): Unit = target match {
    case field: UInt => field := value
    case vec: Vec[_] => vec.foreach(_.asInstanceOf[UInt] := value)
    case other => throw new IllegalArgumentException(s"unsupported UInt-like target: ${other.getClass}")
  }

  def setBoolLike(target: Data, value: Bool): Unit = target match {
    case field: Bool => field := value
    case vec: Vec[_] => vec.foreach(_.asInstanceOf[Bool] := value)
    case other => throw new IllegalArgumentException(s"unsupported Bool-like target: ${other.getClass}")
  }

  def recordField(target: Data, name: String): Option[Data] = target match {
    case record: Record => record.elements.get(name)
    case _ => None
  }

  val loadIn = WireInit(zeroOf(dut.io.ldin.bits))
  loadIn.src(0) := "h8000_0000".U
  loadIn.uop.ctrl.fuOpType := LSUOpType.ld
  loadIn.uop.ctrl.imm := 0.U
  loadIn.uop.cf.pc := "h1000".U

  dut.io.ldin.valid := cycle === 0.U
  dut.io.ldin.bits := loadIn
  dut.io.ldout.ready := true.B

  dut.io.redirect.valid := false.B
  dut.io.redirect.bits := zeroOf(dut.io.redirect.bits)
  dut.io.rsIdx := 0.U
  dut.io.isFirstIssue := true.B

  dut.io.fastpathIn := zeroOf(dut.io.fastpathIn)
  dut.io.loadFastMatch := false.B
  dut.io.loadFastImm := 0.U

  dut.io.tlb.req.ready := true.B
  dut.io.tlb.resp.valid := cycle === 1.U
  dut.io.tlb.resp.bits := zeroOf(dut.io.tlb.resp.bits)
  recordField(dut.io.tlb.resp.bits, "paddr").foreach(setUIntLike(_, "h8000_0000".U))

  dut.io.pmp := zeroOf(dut.io.pmp)

  dut.io.dcache.req.ready := true.B
  dut.io.dcache.resp.valid := cycle === 2.U
  dut.io.dcache.resp.bits := zeroOf(dut.io.dcache.resp.bits)
  dut.io.dcache.resp.bits.miss := true.B
  dut.io.dcache.resp.bits.replay := false.B
  dut.io.dcache.resp.bits.tag_error := false.B

  val dcacheIo = dut.io.dcache.asInstanceOf[Record]
  dcacheIo.elements.get("s1_hit_way").foreach(setUIntLike(_, 1.U))
  dcacheIo.elements.get("debug_s1_hit_way").foreach(setUIntLike(_, 1.U))
  dcacheIo.elements.get("s2_hit").foreach(setBoolLike(_, false.B))
  dcacheIo.elements.get("s1_disable_fast_wakeup").foreach(setBoolLike(_, false.B))
  dcacheIo.elements.get("s1_bank_conflict").foreach(setBoolLike(_, false.B))

  dut.io.sbuffer.forwardMaskFast.foreach(_ := false.B)
  dut.io.sbuffer.forwardMask.foreach(_ := false.B)
  dut.io.sbuffer.forwardData.foreach(_ := 0.U)
  dut.io.sbuffer.dataInvalid := false.B
  dut.io.sbuffer.matchInvalid := false.B

  dut.io.lsq.forward.forwardMaskFast.foreach(_ := false.B)
  dut.io.lsq.forward.forwardMask.foreach(_ := false.B)
  dut.io.lsq.forward.forwardData.foreach(_ := 0.U)
  dut.io.lsq.forward.dataInvalidFast := false.B
  dut.io.lsq.forward.dataInvalid := false.B
  dut.io.lsq.forward.matchInvalid := false.B
  dut.io.lsq.forward.dataInvalidSqIdx := 0.U

  dut.io.lsq.loadViolationQuery.req.ready := true.B
  dut.io.lsq.loadViolationQuery.resp.valid := false.B
  dut.io.lsq.loadViolationQuery.resp.bits := zeroOf(dut.io.lsq.loadViolationQuery.resp.bits)

  dut.io.lsq.ldout.valid := false.B
  dut.io.lsq.ldout.bits := zeroOf(dut.io.lsq.ldout.bits)

  dut.io.lsq.trigger.lqLoadAddrTriggerHitVec.foreach(_ := false.B)

  dut.io.refill.valid := false.B
  dut.io.refill.bits := zeroOf(dut.io.refill.bits)

  dut.io.csrCtrl := zeroOf(dut.io.csrCtrl)

  dut.io.trigger.foreach { trigger =>
    trigger.tdata2 := 0.U
    trigger.matchType := 0.U
    trigger.tEnable := false.B
  }

  io.fastWakeupSeen := dut.io.fastUop.valid
  io.missSeen := dut.io.dcache.resp.valid && dut.io.dcache.resp.bits.miss

  when (cycle === 2.U && dut.io.dcache.resp.valid) {
    assert(!dut.io.fastUop.valid, "fast wakeup must stay low when the dcache response is a miss")
  }

  when (cycle === 5.U) {
    stop()
  }
}

object LoadUnitFastWakeupMain extends App {
  val targetDir = if (args.nonEmpty) args(0) else "build/hwe-loadunit-fastwakeup"
  val baseConfig = new MinimalConfig(1)
  val standaloneConfig = baseConfig.alterPartial {
    case XSCoreParamsKey => baseConfig(XSTileKey).head
  }
  (new ChiselStage).emitVerilog(
    gen = new LoadUnitFastWakeupHarness()(standaloneConfig),
    args = Array("--target-dir", targetDir)
  )
}
EOF

  cat > "${CPP_FILE}" <<'EOF'
#include "VLoadUnitFastWakeupHarness.h"
#include "verilated.h"

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  VLoadUnitFastWakeupHarness top;

  for (int cycle = 0; cycle < 12 && !Verilated::gotFinish(); ++cycle) {
    top.reset = cycle < 2;
    top.clock = 0;
    top.eval();
    top.clock = 1;
    top.eval();
  }

  top.final();
  return Verilated::gotFinish() ? 0 : 1;
}
EOF
}

run_reproducer() {
  write_reproducer_sources

  rm -rf "${BUILD_DIR}" "${OBJ_DIR}"

  export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
  export PATH="${JAVA_HOME}/bin:/tools/bin:/tools/mill/bin:${PATH}"
  if [ -f /home/xiangshan/.mill-version ]; then
    export MILL_VERSION="$(tr -d ' \t\r\n' < /home/xiangshan/.mill-version)"
  else
    export MILL_VERSION="0.9.8"
  fi
  if [ -x /usr/local/bin/install-mill-version ]; then
    /usr/local/bin/install-mill-version "${MILL_VERSION}" >/dev/null
  fi

  /usr/local/bin/mill -i XiangShan.test.runMain hwebench.LoadUnitFastWakeupMain "${BUILD_DIR}" &&
    VERILATOR_ROOT="/tools/v4.210/share/verilator" \
    VERILATOR_BIN="../../bin/verilator_bin" \
    /tools/v4.210/bin/verilator --assert --cc "${BUILD_DIR}/${TOP_NAME}.v" \
      --exe "${CPP_FILE}" --build &&
    "${OBJ_DIR}/V${TOP_NAME}"
}

if run_reproducer; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi
