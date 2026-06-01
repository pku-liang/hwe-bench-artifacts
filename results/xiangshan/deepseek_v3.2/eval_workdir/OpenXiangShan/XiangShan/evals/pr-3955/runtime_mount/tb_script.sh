#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export MILL_VERSION="${MILL_VERSION:-0.12.3}"
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/mill/bin:$RISCV_HOME/bin:$PATH"

mkdir -p src/test/scala/xiangshan/backend/fu/NewCSR

cat > src/test/scala/xiangshan/backend/fu/NewCSR/HweMstatusSdtSpec.scala <<'EOF'
package xiangshan.backend.fu.NewCSR

import chisel3._
import chiseltest._
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import org.chipsalliance.cde.config.Parameters
import xiangshan.backend.fu.NewCSR.CSRBundles.RobCommitCSR
import top.DefaultConfig
import xiangshan.{XSCoreParamsKey, XSTileKey}

class HweMstatusSdtHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val dte = Input(Bool())
    val writeMstatus = Input(Bool())
    val writeSstatus = Input(Bool())
    val sdt = Input(Bool())
    val mstatusSdt = Output(Bool())
    val sstatusSdt = Output(Bool())
  })

  val dut = Module(new MstatusModule)

  dut.robCommit := 0.U.asTypeOf(new RobCommitCSR)
  dut.writeFCSR := false.B
  dut.writeVCSR := false.B
  dut.isVirtMode := false.B

  val menvcfg = WireInit(0.U.asTypeOf(new MEnvCfg))
  menvcfg.DTE := io.dte
  dut.menvcfg := menvcfg

  val sdtMask = (1.U(64.W) << 24).asUInt
  val writeData = Mux(io.sdt, sdtMask, 0.U(64.W))

  dut.w.wen := io.writeMstatus
  dut.w.wdata := writeData

  dut.wAliasSstatus.wen := io.writeSstatus
  dut.wAliasSstatus.wdata := writeData

  dut.trapToM := DontCare
  dut.trapToM.privState.valid := false.B
  dut.trapToM.mstatus.valid := false.B
  dut.trapToM.mepc.valid := false.B
  dut.trapToM.mcause.valid := false.B
  dut.trapToM.mtval.valid := false.B
  dut.trapToM.mtval2.valid := false.B
  dut.trapToM.mtinst.valid := false.B

  dut.trapToHS := DontCare
  dut.trapToHS.privState.valid := false.B
  dut.trapToHS.mstatus.valid := false.B
  dut.trapToHS.hstatus.valid := false.B
  dut.trapToHS.sepc.valid := false.B
  dut.trapToHS.scause.valid := false.B
  dut.trapToHS.stval.valid := false.B
  dut.trapToHS.htval.valid := false.B
  dut.trapToHS.htinst.valid := false.B

  dut.retFromD := DontCare
  dut.retFromD.privState.valid := false.B
  dut.retFromD.dcsr.valid := false.B
  dut.retFromD.mstatus.valid := false.B
  dut.retFromD.debugMode.valid := false.B
  dut.retFromD.debugIntrEnable.valid := false.B
  dut.retFromD.targetPc.valid := false.B

  dut.retFromM := DontCare
  dut.retFromM.privState.valid := false.B
  dut.retFromM.mstatus.valid := false.B
  dut.retFromM.vsstatus.valid := false.B
  dut.retFromM.targetPc.valid := false.B

  dut.retFromMN := DontCare
  dut.retFromMN.privState.valid := false.B
  dut.retFromMN.mnstatus.valid := false.B
  dut.retFromMN.mstatus.valid := false.B
  dut.retFromMN.vsstatus.valid := false.B
  dut.retFromMN.targetPc.valid := false.B

  dut.retFromS := DontCare
  dut.retFromS.privState.valid := false.B
  dut.retFromS.mstatus.valid := false.B
  dut.retFromS.hstatus.valid := false.B
  dut.retFromS.vsstatus.valid := false.B
  dut.retFromS.targetPc.valid := false.B

  io.mstatusSdt := dut.mstatus.SDT.asBool
  io.sstatusSdt := dut.sstatus.SDT.asBool
}

class HweMstatusSdtSpec extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  private val baseConfig = new DefaultConfig
  implicit val defaultConfig: Parameters = baseConfig.alterPartial {
    case XSCoreParamsKey => baseConfig(XSTileKey).head
  }

  behavior of "MstatusModule SDT handling"

  it should "keep mstatus.sdt visible and block hidden sstatus alias writes when dte is off" in {
    test(new HweMstatusSdtHarness) { dut =>
      dut.io.dte.poke(false.B)
      dut.io.writeMstatus.poke(false.B)
      dut.io.writeSstatus.poke(false.B)
      dut.io.sdt.poke(false.B)

      dut.clock.step(2)

      dut.io.sdt.poke(true.B)
      dut.io.writeMstatus.poke(true.B)
      dut.clock.step()
      dut.io.writeMstatus.poke(false.B)
      dut.io.sdt.poke(false.B)
      dut.clock.step()

      dut.io.mstatusSdt.expect(true.B)
      dut.io.sstatusSdt.expect(false.B)

      dut.io.writeMstatus.poke(true.B)
      dut.clock.step()
      dut.io.writeMstatus.poke(false.B)
      dut.clock.step()

      dut.io.mstatusSdt.expect(false.B)
      dut.io.sstatusSdt.expect(false.B)

      dut.io.sdt.poke(true.B)
      dut.io.writeSstatus.poke(true.B)
      dut.clock.step()
      dut.io.writeSstatus.poke(false.B)
      dut.io.sdt.poke(false.B)
      dut.clock.step()

      dut.io.mstatusSdt.expect(false.B)
      dut.io.sstatusSdt.expect(false.B)

      dut.io.dte.poke(true.B)
      dut.clock.step()

      dut.io.mstatusSdt.expect(false.B)
      dut.io.sstatusSdt.expect(false.B)
    }
  }
}
EOF

test_name="mstatus-sdt"
test_target="xiangshan.backend.fu.NewCSR.HweMstatusSdtSpec"
status=0

echo "HWE_BENCH_RESULTS_START"
if timeout 1200s mill -i xiangshan.test.testOnly "$test_target"; then
  echo "TEST: ${test_name} ... PASS"
else
  status=$?
  echo "TEST: ${test_name} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
