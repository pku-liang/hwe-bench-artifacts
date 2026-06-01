#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export VERILATOR_BIN="${VERILATOR_BIN:-verilator_bin}"
if [[ -f .mill-version ]]; then
  export MILL_VERSION="$(tr -d ' \t\r\n' < .mill-version)"
else
  export MILL_VERSION="${MILL_VERSION:-0.11.8}"
fi
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/mill/bin:$VERILATOR_ROOT/bin:$RISCV_HOME/bin:$PATH"

/usr/local/bin/install-mill-version "$MILL_VERSION"
MILL_BIN="/tools/mill/bin/mill-${MILL_VERSION}"

mkdir -p src/main/scala/xiangshan/mem
mkdir -p build/loadunit_replay

log_dir="/home/xiangshan/build/loadunit_replay"
gen_log="${log_dir}/loadunit_replay_gen.log"
verilator_log="${log_dir}/loadunit_replay_verilator.log"
make_log="${log_dir}/loadunit_replay_make.log"

cat > src/main/scala/xiangshan/mem/LoadUnitReplayWrapperMain.scala <<'EOF'
package xiangshan.mem

import chipsalliance.rocketchip.config.Parameters
import chisel3._
import chisel3.util._
import chisel3.stage.ChiselStage
import top.DefaultConfig
import xiangshan._

class LoadUnitReplayWrapper(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val issueValid = Input(Bool())
    val issueAddr = Input(UInt(64.W))
    val dcacheReplay = Input(Bool())
    val refillValid = Input(Bool())
    val refillAddr = Input(UInt(64.W))
    val feedbackValid = Output(Bool())
    val feedbackHit = Output(Bool())
    val feedbackSourceType = Output(UInt(3.W))
  })

  val dut = Module(new LoadUnit)

  dut.io.ldin.valid := io.issueValid
  dut.io.ldin.bits := 0.U.asTypeOf(dut.io.ldin.bits)
  dut.io.ldin.bits.src(0) := io.issueAddr
  dut.io.ldin.bits.uop.ctrl.fuOpType := LSUOpType.ld

  dut.io.ldout.ready := true.B

  dut.io.redirect.valid := false.B
  dut.io.redirect.bits := 0.U.asTypeOf(dut.io.redirect.bits)
  dut.io.rsIdx := 0.U
  dut.io.isFirstIssue := true.B

  dut.io.dcache.req.ready := true.B
  dut.io.dcache.resp.valid := true.B
  dut.io.dcache.resp.bits := 0.U.asTypeOf(dut.io.dcache.resp.bits)
  dut.io.dcache.resp.bits.miss := io.dcacheReplay
  dut.io.dcache.resp.bits.replay := io.dcacheReplay
  dut.io.dcache.s1_hit_way := 0.U
  dut.io.dcache.s1_disable_fast_wakeup := false.B
  dut.io.dcache.s1_bank_conflict := false.B

  dut.io.tlb.req.ready := true.B
  dut.io.tlb.resp.valid := true.B
  dut.io.tlb.resp.bits := 0.U.asTypeOf(dut.io.tlb.resp.bits)
  dut.io.tlb.resp.bits.paddr := io.issueAddr.asTypeOf(dut.io.tlb.resp.bits.paddr)

  dut.io.pmp := 0.U.asTypeOf(dut.io.pmp)

  dut.io.lsq.ldout.valid := false.B
  dut.io.lsq.ldout.bits := 0.U.asTypeOf(dut.io.lsq.ldout.bits)
  dut.io.lsq.forward.forwardMaskFast := 0.U.asTypeOf(dut.io.lsq.forward.forwardMaskFast)
  dut.io.lsq.forward.forwardMask := 0.U.asTypeOf(dut.io.lsq.forward.forwardMask)
  dut.io.lsq.forward.forwardData := 0.U.asTypeOf(dut.io.lsq.forward.forwardData)
  dut.io.lsq.forward.dataInvalidFast := false.B
  dut.io.lsq.forward.dataInvalid := false.B
  dut.io.lsq.forward.matchInvalid := false.B
  dut.io.lsq.forward.dataInvalidSqIdx := 0.U
  dut.io.lsq.loadViolationQuery.req.ready := true.B
  dut.io.lsq.loadViolationQuery.resp.valid := false.B
  dut.io.lsq.loadViolationQuery.resp.bits := 0.U.asTypeOf(dut.io.lsq.loadViolationQuery.resp.bits)
  dut.io.lsq.trigger.lqLoadAddrTriggerHitVec := 0.U.asTypeOf(dut.io.lsq.trigger.lqLoadAddrTriggerHitVec)

  dut.io.sbuffer.forwardMaskFast := 0.U.asTypeOf(dut.io.sbuffer.forwardMaskFast)
  dut.io.sbuffer.forwardMask := 0.U.asTypeOf(dut.io.sbuffer.forwardMask)
  dut.io.sbuffer.forwardData := 0.U.asTypeOf(dut.io.sbuffer.forwardData)
  dut.io.sbuffer.dataInvalid := false.B
  dut.io.sbuffer.matchInvalid := false.B

  dut.io.fastpathIn.foreach { in =>
    in.valid := false.B
    in.data := 0.U
  }
  dut.io.loadFastMatch := 0.U

  dut.io.csrCtrl := 0.U.asTypeOf(dut.io.csrCtrl)

  dut.io.trigger.foreach { trigger =>
    trigger.tdata2 := 0.U
    trigger.matchType := 0.U
    trigger.tEnable := false.B
  }

  dut.io.elements.get("refill").foreach { refillPort =>
    val refill = refillPort.asInstanceOf[Record]
    refill.elements("valid").asInstanceOf[Bool] := io.refillValid
    val bits = refill.elements("bits").asInstanceOf[Record]
    bits.elements("addr").asInstanceOf[UInt] := io.refillAddr.asTypeOf(bits.elements("addr"))
    bits.elements("data").asInstanceOf[UInt] := 0.U
    if (bits.elements.contains("error")) bits.elements("error").asInstanceOf[Bool] := false.B
    if (bits.elements.contains("data_raw")) bits.elements("data_raw").asInstanceOf[UInt] := 0.U
    if (bits.elements.contains("hasdata")) bits.elements("hasdata").asInstanceOf[Bool] := false.B
    if (bits.elements.contains("refill_done")) bits.elements("refill_done").asInstanceOf[Bool] := false.B
  }

  io.feedbackValid := dut.io.feedbackSlow.valid
  io.feedbackHit := dut.io.feedbackSlow.bits.hit
  io.feedbackSourceType := dut.io.feedbackSlow.bits.sourceType
}

object LoadUnitReplayWrapperMain extends App {
  val config = new DefaultConfig(1)
  implicit val p: Parameters = config.alterPartial({
    case XSCoreParamsKey => config(XSTileKey).head
  })
  (new ChiselStage).emitVerilog(
    new LoadUnitReplayWrapper,
    Array("--target-dir", "build/loadunit_replay")
  )
}
EOF

cat > build/loadunit_replay/loadunit_replay_tb.cpp <<'EOF'
#include "VLoadUnitReplayWrapper.h"
#include "verilated.h"

#include <cstdint>
#include <iostream>

static void tick(VLoadUnitReplayWrapper* top) {
  top->clock = 0;
  top->eval();
  top->clock = 1;
  top->eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  auto* top = new VLoadUnitReplayWrapper;

  const uint64_t addr = 0x1000ULL;

  top->reset = 1;
  top->io_issueValid = 0;
  top->io_issueAddr = addr;
  top->io_dcacheReplay = 0;
  top->io_refillValid = 0;
  top->io_refillAddr = 0;
  tick(top);
  tick(top);

  top->reset = 0;
  tick(top);

  top->io_issueValid = 1;
  top->io_issueAddr = addr;
  tick(top);

  top->io_issueValid = 0;
  tick(top);

  top->io_dcacheReplay = 1;
  top->io_refillValid = 1;
  top->io_refillAddr = addr;
  tick(top);

  top->io_dcacheReplay = 0;
  bool saw_feedback = top->io_feedbackValid;
  bool saw_hit = top->io_feedbackHit;
  uint32_t saw_source = top->io_feedbackSourceType;

  for (int i = 0; i < 3 && !saw_feedback; ++i) {
    tick(top);
    saw_feedback = top->io_feedbackValid;
    saw_hit = top->io_feedbackHit;
    saw_source = top->io_feedbackSourceType;
  }

  delete top;

  if (!saw_feedback) {
    std::cerr << "feedbackSlow.valid did not assert" << std::endl;
    return 2;
  }
  if (saw_source != 1) {
    std::cerr << "unexpected feedback source: " << saw_source << std::endl;
    return 3;
  }
  if (!saw_hit) {
    std::cerr << "matching refill did not cancel the replay" << std::endl;
    return 4;
  }

  return 0;
}
EOF

test_name="loadunit_refill_replay"
echo "HWE_BENCH_RESULTS_START"
set +e
"$MILL_BIN" -i XiangShan.runMain xiangshan.mem.LoadUnitReplayWrapperMain >"$gen_log" 2>&1
status=$?
if [[ $status -eq 0 ]]; then
  verilator --cc /home/xiangshan/build/loadunit_replay/LoadUnitReplayWrapper.v \
    --top-module LoadUnitReplayWrapper \
    --Mdir /home/xiangshan/build/loadunit_replay/obj_dir \
    --exe /home/xiangshan/build/loadunit_replay/loadunit_replay_tb.cpp \
    >"$verilator_log" 2>&1
  status=$?
fi
if [[ $status -eq 0 ]]; then
  if [[ -x "$VERILATOR_ROOT/share/verilator/bin/verilator_includer" ]]; then
    sed -i 's#^VERILATOR_ROOT = .*#VERILATOR_ROOT = /tools/verilator/share/verilator#' \
      /home/xiangshan/build/loadunit_replay/obj_dir/VLoadUnitReplayWrapper.mk
  fi
  make -C /home/xiangshan/build/loadunit_replay/obj_dir -f VLoadUnitReplayWrapper.mk VLoadUnitReplayWrapper \
    >"$make_log" 2>&1
  status=$?
fi
if [[ $status -eq 0 ]]; then
  /home/xiangshan/build/loadunit_replay/obj_dir/VLoadUnitReplayWrapper
  status=$?
fi
set -e
if [[ $status -eq 0 ]]; then
  echo "TEST: ${test_name} ... PASS"
else
  if [[ -f "$gen_log" ]]; then tail -n 40 "$gen_log"; fi
  if [[ -f "$verilator_log" ]]; then tail -n 40 "$verilator_log"; fi
  if [[ -f "$make_log" ]]; then tail -n 40 "$make_log"; fi
  echo "TEST: ${test_name} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit $status
