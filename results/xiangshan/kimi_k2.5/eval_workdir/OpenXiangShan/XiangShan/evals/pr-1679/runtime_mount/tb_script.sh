#!/bin/bash
set -euo pipefail

cd /home/xiangshan

if [[ -f .mill-version ]]; then
  export MILL_VERSION
  MILL_VERSION="$(tr -d ' \t\r\n' < .mill-version)"
fi

if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/java" ]]; then
  export PATH="${JAVA_HOME}/bin:${PATH}"
fi

TB_SCALA_DIR="/home/xiangshan/src/main/scala/xiangshan/backend/rob"
TB_BUILD_DIR="/home/xiangshan/build/rob_commit_instr_perf"
TB_VERILATOR_ROOT="/home/xiangshan/.tbtools/verilator"
TB_TEST_NAME="rob_commit_instr_perf"

rm -rf "$TB_BUILD_DIR" /home/xiangshan/obj_dir "$TB_VERILATOR_ROOT"
mkdir -p "$TB_SCALA_DIR" "$TB_BUILD_DIR" "$TB_VERILATOR_ROOT/bin"

cat > "$TB_SCALA_DIR/RobCommitInstrHarnessMain.scala" <<'EOF'
package xiangshan.backend.rob

import chipsalliance.rocketchip.config.Parameters
import chisel3._
import chisel3.stage.ChiselStage
import chisel3.util._
import freechips.rocketchip.diplomacy.{LazyModule, LazyModuleImp}
import top.MinimalConfig
import xiangshan._

class DummyWritebackSource(implicit p: Parameters) extends LazyModule with HasWritebackSource {
  private val exuPorts = Seq(
    Seq(JumpCSRExeUnitCfg),
    Seq(LdExeUnitCfg),
    Seq(LdExeUnitCfg),
    Seq(StaExeUnitCfg),
    Seq(StaExeUnitCfg)
  )

  override val writebackSourceParams: Seq[WritebackSourceParams] = Seq(new WritebackSourceParams(exuPorts))
  override lazy val writebackSourceImp: HasWritebackSourceImp = module

  lazy val module = new LazyModuleImp(this) with HasWritebackSourceImp {
    val io = IO(new Bundle {
      val wb = Input(Vec(exuPorts.length, Valid(new ExuOutput)))
    })

    override def writebackSource: Option[Seq[Seq[Valid[ExuOutput]]]] = Some(Seq(io.wb.toSeq))
  }
}

class RobCommitInstrHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val enq = Input(Bool())
    val wfiEvent = Input(Bool())
    val wbValid = Input(Bool())
    val wbRobIdx = Input(new RobPtr)
    val allocated = Output(new RobPtr)
    val commitUopPerf = Output(UInt(6.W))
    val commitInstrPerf = Output(UInt(6.W))
  })

  val source = LazyModule(new DummyWritebackSource)
  val rob = LazyModule(new Rob)
  rob.addWritebackSink(Seq(source))

  val sourceMod = Module(source.module)
  val robMod = Module(rob.module)
  rob.generateWritebackIO(Some(source), Some(sourceMod))

  val enqUop = WireInit(0.U.asTypeOf(new MicroOp))
  enqUop.ctrl.fuType := FuType.csr
  enqUop.ctrl.fuOpType := CSROpType.wfi
  enqUop.ctrl.commitType := CommitType.NORMAL
  enqUop.cf.pc := "h1000".U

  robMod.io.hartId := 0.U
  robMod.io.redirect.valid := false.B
  robMod.io.redirect.bits := 0.U.asTypeOf(new Redirect)
  robMod.io.enq.needAlloc.foreach(_ := false.B)
  robMod.io.enq.req.foreach { req =>
    req.valid := false.B
    req.bits := 0.U.asTypeOf(new MicroOp)
  }
  robMod.io.enq.needAlloc(0) := io.enq
  robMod.io.enq.req(0).valid := io.enq
  robMod.io.enq.req(0).bits := enqUop
  robMod.io.csr.intrBitSet := false.B
  robMod.io.csr.trapTarget := 0.U
  robMod.io.csr.isXRet := false.B
  robMod.io.csr.wfiEvent := io.wfiEvent

  sourceMod.io.wb.foreach { wb =>
    wb.valid := false.B
    wb.bits := 0.U.asTypeOf(new ExuOutput)
  }
  sourceMod.io.wb(0).valid := io.wbValid
  sourceMod.io.wb(0).bits.uop.robIdx := io.wbRobIdx

  private def perf(name: String): UInt = robMod.getPerfEvents.collectFirst {
    case (n, value) if n.trim == name => value
  }.get

  io.allocated := robMod.io.enq.resp(0)
  io.commitUopPerf := perf("rob_commitUop")
  io.commitInstrPerf := perf("rob_commitInstr")
}

object RobCommitInstrHarnessMain extends App {
  implicit val p: Parameters = new MinimalConfig(1).alter((site, here, up) => {
    case XSCoreParamsKey => up(XSTileKey).head
  })

  (new ChiselStage).emitVerilog(
    new RobCommitInstrHarness,
    Array("--target-dir", "build/rob_commit_instr_perf")
  )
}
EOF

cat > "$TB_BUILD_DIR/tb.cpp" <<'EOF'
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include "verilated.h"
#include "VRobCommitInstrHarness.h"

static void tick(VRobCommitInstrHarness* top, uint64_t& uop_total, uint64_t& instr_total) {
  top->clock = 1;
  top->eval();
  top->clock = 0;
  top->eval();
  uop_total += top->io_commitUopPerf;
  instr_total += top->io_commitInstrPerf;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  auto* top = new VRobCommitInstrHarness;

  uint64_t uop_total = 0;
  uint64_t instr_total = 0;

  top->clock = 0;
  top->reset = 1;
  top->io_enq = 0;
  top->io_wfiEvent = 0;
  top->io_wbValid = 0;
  top->io_wbRobIdx_flag = 0;
  top->io_wbRobIdx_value = 0;
  top->eval();

  tick(top, uop_total, instr_total);
  tick(top, uop_total, instr_total);

  top->reset = 0;
  top->eval();

  top->io_enq = 1;
  top->eval();
  const uint8_t rob_flag = top->io_allocated_flag;
  const uint8_t rob_value = top->io_allocated_value;
  tick(top, uop_total, instr_total);

  top->io_enq = 0;
  top->io_wbRobIdx_flag = rob_flag;
  top->io_wbRobIdx_value = rob_value;
  top->io_wbValid = 1;
  tick(top, uop_total, instr_total);

  top->io_wbValid = 0;
  tick(top, uop_total, instr_total);
  tick(top, uop_total, instr_total);

  top->io_wfiEvent = 1;
  tick(top, uop_total, instr_total);
  top->io_wfiEvent = 0;

  for (int i = 0; i < 12; ++i) {
    tick(top, uop_total, instr_total);
  }

  std::cout << "commit_uop_total=" << uop_total << "\n";
  std::cout << "commit_instr_total=" << instr_total << "\n";

  delete top;

  if (uop_total != 1) {
    std::cerr << "unexpected commit_uop_total" << std::endl;
    return 2;
  }
  if (instr_total != 1) {
    std::cerr << "unexpected commit_instr_total" << std::endl;
    return 3;
  }
  return 0;
}
EOF

ln -sfn /tools/verilator/bin/verilator_bin "$TB_VERILATOR_ROOT/bin/verilator_bin"
ln -sfn /tools/verilator/share/verilator/bin/verilator_includer "$TB_VERILATOR_ROOT/bin/verilator_includer"
ln -sfn /tools/verilator/share/verilator/include "$TB_VERILATOR_ROOT/include"

status=0

if ! mill -i XiangShan.runMain xiangshan.backend.rob.RobCommitInstrHarnessMain > "$TB_BUILD_DIR/mill.log" 2>&1; then
  status=1
  echo "[ERROR] Mill elaboration failed" >&2
  tail -n 80 "$TB_BUILD_DIR/mill.log" >&2 || true
fi

if [[ $status -eq 0 ]]; then
  if ! VERILATOR_ROOT="$TB_VERILATOR_ROOT" PATH="/tools/verilator/bin:${PATH}" \
    verilator --cc --build --top-module RobCommitInstrHarness \
      --exe "$TB_BUILD_DIR/tb.cpp" \
      "$TB_BUILD_DIR/RobCommitInstrHarness.v" \
      "$TB_BUILD_DIR/DifftestBasicInstrCommit.v" \
      "$TB_BUILD_DIR/DifftestBasicTrapEvent.v" \
      -CFLAGS "-std=c++17" -Wno-fatal > "$TB_BUILD_DIR/verilator.log" 2>&1; then
    status=1
    echo "[ERROR] Verilator build failed" >&2
    tail -n 80 "$TB_BUILD_DIR/verilator.log" >&2 || true
  fi
fi

if [[ $status -eq 0 ]]; then
  if ! /home/xiangshan/obj_dir/VRobCommitInstrHarness > "$TB_BUILD_DIR/sim.log" 2>&1; then
    status=1
  fi
  cat "$TB_BUILD_DIR/sim.log"
fi

echo "HWE_BENCH_RESULTS_START"
if [[ $status -eq 0 ]]; then
  echo "TEST: ${TB_TEST_NAME} ... PASS"
else
  echo "TEST: ${TB_TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit $status
