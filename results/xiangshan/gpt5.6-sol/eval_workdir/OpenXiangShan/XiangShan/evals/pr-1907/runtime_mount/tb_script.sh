#!/bin/bash
set -euo pipefail

cd /home/xiangshan

python3 - <<'PY'
from pathlib import Path

ctrlblock = Path("/home/xiangshan/src/main/scala/xiangshan/backend/CtrlBlock.scala")
s = ctrlblock.read_text()
if "hweWrongPathVsetInDecode" not in s:
    lines = s.splitlines()

    for i, line in enumerate(lines):
        if "val debug_vconfig_rat" in line:
            lines.insert(i + 1, "    val hweWrongPathVsetInDecode = Output(Bool())")
            break
    else:
        raise SystemExit("CtrlBlock debug vconfig IO anchor not found")

    for i, line in enumerate(lines):
        if "decode.io.csrCtrl :=" in line:
            lines.insert(i, '  val hwePendingWindow = RegNext(io.frontend.toFtq.redirect.valid, init = false.B)')
            lines.insert(i + 1, '  io.hweWrongPathVsetInDecode := hwePendingWindow && decode.io.in(0).valid && (decode.io.in(0).bits.instr === "hcc05f057".U(32.W))')
            break
    else:
        raise SystemExit("CtrlBlock decode csr control anchor not found")

    ctrlblock.write_text("\n".join(lines) + "\n")
PY

cat > /home/xiangshan/src/main/scala/xiangshan/backend/CtrlBlockRedirectVsetMain.scala <<'EOF'
package xiangshan.backend

import chisel3._
import chisel3.util._
import chipsalliance.rocketchip.config.Parameters
import freechips.rocketchip.diplomacy.LazyModule
import top.{Generator, MinimalConfig, SFC}
import xiangshan._
import xiangshan.backend.exu.ExuConfig
import xiangshan.frontend.BrType

object CtrlBlockRedirectVsetMain {
  def config: Parameters = {
    val base = (new MinimalConfig(1)).alter((site, here, up) => {
      case DebugOptionsKey => up(DebugOptionsKey).copy(
        EnableDifftest = false,
        AlwaysBasicDiff = false,
        EnablePerfDebug = false,
        EnableTopDown = false
      )
    })
    base.alterPartial {
      case XSCoreParamsKey => base(XSTileKey).head
    }
  }

  def dpExuConfigGroups(implicit p: Parameters): Seq[Seq[Seq[ExuConfig]]] = {
    val exu = p(XSCoreParamsKey).exuParameters
    val intLaneCfgs = Seq(AluExeUnitCfg, MulDivExeUnitCfg, JumpCSRExeUnitCfg, LdExeUnitCfg, StaExeUnitCfg, StdExeUnitCfg)
    val vecLaneCfgs = Seq(FmacExeUnitCfg, FmiscExeUnitCfg)

    val intDpPorts = (0 until exu.AluCnt).map { i =>
      if (i < exu.JmpCnt) Seq(0, 1, 2)
      else if (i < 2 * exu.MduCnt) Seq(0, 1)
      else Seq(0)
    }
    val lsDpPorts =
      (0 until exu.LduCnt).map(_ => Seq(3)) ++
      (0 until exu.StuCnt).map(_ => Seq(4)) ++
      (0 until exu.StuCnt).map(_ => Seq(5))
    val fpDpPorts = (0 until exu.FmacCnt).map { i =>
      if (i < 2 * exu.FmiscCnt) Seq(0, 1) else Seq(0)
    }

    val intDispatchPorts = intDpPorts ++ lsDpPorts
    val vecDispatchPorts = fpDpPorts
    val intDpExu = intDispatchPorts.map(_.map(intLaneCfgs(_)))
    val vecDpExu = vecDispatchPorts.map(_.map(vecLaneCfgs(_)))

    Seq(
      intDpExu.take(exu.AluCnt),
      intDpExu.drop(exu.AluCnt),
      vecDpExu
    )
  }

  def main(args: Array[String]): Unit = {
    implicit val p: Parameters = config
    Generator.execute(
      Array("--target-dir", "build/ctrlblock-repro", "-X", "verilog", "--remove-assert"),
      new CtrlBlockRedirectVsetHarness,
      SFC
    )
  }
}

class CtrlBlockRedirectVsetHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val memViolationValid = Input(Bool())
    val cfValid = Input(Bool())
    val cfInstr = Input(UInt(32.W))
    val frontendRedirectValid = Output(Bool())
    val pendingWindow = Output(Bool())
    val wrongPathVsetInDecode = Output(Bool())
    val sawVaddDispatch = Output(Bool())
    val vaddVconfig = Output(UInt(16.W))
  })

  private object DummyWbSource extends HasWritebackSource {
    override val writebackSourceParams: Seq[WritebackSourceParams] = Seq(
      new WritebackSourceParams(Seq(
        Seq(JumpCSRExeUnitCfg),
        Seq(LdExeUnitCfg),
        Seq(LdExeUnitCfg),
        Seq(StaExeUnitCfg),
        Seq(StaExeUnitCfg)
      ))
    )
    override val writebackSourceImp: HasWritebackSourceImp = new HasWritebackSourceImp {}
  }

  private val ctrlBlock = LazyModule(new CtrlBlock(CtrlBlockRedirectVsetMain.dpExuConfigGroups))
  ctrlBlock.addWritebackSink(Seq(DummyWbSource))
  private val dut = Module(ctrlBlock.module)

  dut.io <> WireDefault(0.U.asTypeOf(dut.io))

  dut.io.dispatch.foreach(_.ready := true.B)
  dut.io.rsReady.foreach(_ := true.B)
  dut.io.enqLsq.canAccept := true.B
  dut.io.enqLsq.resp.foreach(_ := 0.U.asTypeOf(dut.io.enqLsq.resp.head))
  dut.io.vconfigReadPort.data := 0.U
  dut.perfinfo := 0.U.asTypeOf(dut.perfinfo)

  dut.io.frontend.fromFtq.pc_mem_wen := true.B
  dut.io.frontend.fromFtq.pc_mem_waddr := 0.U
  dut.io.frontend.fromFtq.pc_mem_wdata := 0.U.asTypeOf(dut.io.frontend.fromFtq.pc_mem_wdata)
  dut.io.frontend.fromFtq.pc_mem_wdata.startAddr := "h80000000".U
  dut.io.frontend.fromFtq.pc_mem_wdata.nextLineAddr := "h80000020".U
  dut.io.frontend.fromFtq.newest_entry_target := "h80000000".U
  dut.io.frontend.fromFtq.newest_entry_ptr := 0.U.asTypeOf(dut.io.frontend.fromFtq.newest_entry_ptr)

  dut.io.frontend.cfVec.foreach { cf =>
    cf.valid := false.B
    cf.bits := 0.U.asTypeOf(cf.bits)
  }
  val cf = dut.io.frontend.cfVec.head
  cf.valid := io.cfValid
  cf.bits.instr := io.cfInstr
  cf.bits.pc := "h80000000".U
  cf.bits.foldpc := 0.U
  cf.bits.pd.valid := true.B
  cf.bits.pd.isRVC := false.B
  cf.bits.pd.brType := BrType.notCFI

  dut.io.memoryViolation.valid := io.memViolationValid
  dut.io.memoryViolation.bits := 0.U.asTypeOf(dut.io.memoryViolation.bits)
  dut.io.memoryViolation.bits.level := RedirectLevel.flushAfter

  val vaddInstr = "h02820457".U(32.W)
  val sawVaddDispatchReg = RegInit(false.B)
  val vaddVconfigReg = RegInit(0.U(16.W))
  val vaddHits = dut.io.dispatch.map(d => d.fire && d.bits.cf.instr === vaddInstr)
  when(vaddHits.reduce(_ || _)) {
    sawVaddDispatchReg := true.B
    vaddVconfigReg := Mux1H(vaddHits, dut.io.dispatch.map(_.bits.ctrl.vconfig))
  }

  io.frontendRedirectValid := dut.io.frontend.toFtq.redirect.valid
  io.pendingWindow := RegNext(dut.io.frontend.toFtq.redirect.valid, init = false.B)
  io.wrongPathVsetInDecode := dut.io.hweWrongPathVsetInDecode
  io.sawVaddDispatch := sawVaddDispatchReg
  io.vaddVconfig := vaddVconfigReg
}
EOF

cat > /home/xiangshan/sim_main.cpp <<'EOF'
#include "VCtrlBlockRedirectVsetHarness.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>

static void step(VCtrlBlockRedirectVsetHarness& top) {
  top.clock = 0;
  top.eval();
  top.clock = 1;
  top.eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Verilated::assertOn(false);
  VCtrlBlockRedirectVsetHarness top;

  const uint32_t vsetivli = 0xcc05f057u;
  const uint32_t vaddvv = 0x02820457u;
  bool sentMemViolation = false;
  bool sentWrongPathVset = false;
  bool sentRightPathVadd = false;
  bool sawPendingWindow = false;
  bool sawWrongPathVsetInDecode = false;

  top.reset = 1;
  top.io_memViolationValid = 0;
  top.io_cfValid = 0;
  top.io_cfInstr = 0;
  for (int i = 0; i < 10; ++i) step(top);
  top.reset = 0;
  for (int i = 0; i < 4; ++i) step(top);

  for (int cycle = 0; cycle < 80; ++cycle) {
    top.io_memViolationValid = 0;
    top.io_cfValid = 0;
    top.io_cfInstr = 0;

    if (!sentMemViolation) {
      top.io_memViolationValid = 1;
      sentMemViolation = true;
    } else if (!sentWrongPathVset && top.io_pendingWindow) {
      top.io_cfValid = 1;
      top.io_cfInstr = vsetivli;
      sentWrongPathVset = true;
      sawPendingWindow = true;
    } else if (sentWrongPathVset && !sentRightPathVadd) {
      top.io_cfValid = 1;
      top.io_cfInstr = vaddvv;
      sentRightPathVadd = true;
    }

    top.clock = 0;
    top.eval();
    if (top.io_wrongPathVsetInDecode) {
      sawWrongPathVsetInDecode = true;
    }
    top.clock = 1;
    top.eval();
    if (top.io_wrongPathVsetInDecode) {
      sawWrongPathVsetInDecode = true;
    }

    if (top.io_sawVaddDispatch) {
      std::fprintf(stderr,
                   "pending_window=%d wrong_path_vset_in_decode=%d vadd_vconfig=0x%x\n",
                   sawPendingWindow ? 1 : 0,
                   sawWrongPathVsetInDecode ? 1 : 0,
                   (unsigned)top.io_vaddVconfig);
      return sawPendingWindow && !sawWrongPathVsetInDecode && top.io_vaddVconfig == 0 ? 0 : 1;
    }
  }

  if (!sawPendingWindow) {
    std::fprintf(stderr, "pending window not observed\n");
    return 2;
  }
  if (sawWrongPathVsetInDecode) {
    std::fprintf(stderr, "wrong-path vset reached decode during pending redirect\n");
    return 4;
  }
  std::fprintf(stderr, "vadd dispatch not observed\n");
  return 3;
}
EOF

cat > /home/xiangshan/run_ctrlblock_repro.sh <<'EOF'
#!/bin/bash
set -euo pipefail

cd /home/xiangshan
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export MILL_VERSION=0.9.8

rm -rf build/ctrlblock-repro obj_dir
/usr/local/bin/mill -i XiangShan.runMain xiangshan.backend.CtrlBlockRedirectVsetMain
verilator --cc build/ctrlblock-repro/*.v --top-module CtrlBlockRedirectVsetHarness --exe sim_main.cpp -CFLAGS -std=c++17 --build -j 4
./obj_dir/VCtrlBlockRedirectVsetHarness
EOF
chmod +x /home/xiangshan/run_ctrlblock_repro.sh

echo "HWE_BENCH_RESULTS_START"
if timeout 1200 bash /home/xiangshan/run_ctrlblock_repro.sh
then
  echo "TEST: ctrlblock_redirect_vset ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  status=$?
  echo "TEST: ctrlblock_redirect_vset ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "$status"
fi

