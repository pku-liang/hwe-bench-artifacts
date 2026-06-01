#!/bin/bash
set -u

cd /home/xiangshan || exit 1

export LANG=C.UTF-8
export LC_ALL=C.UTF-8
export MILL_VERSION="$(cat .mill-version)"

TEST_NAME="dispatch_single_step_redirect_reuse"
TEST_CLASS="xiangshan.backend.dispatch.DispatchSingleStepRedirectReuseTest"
TEST_SRC="src/test/scala/xiangshan/backend/dispatch/DispatchSingleStepRedirectReuseTest.scala"

mkdir -p "$(dirname "$TEST_SRC")"

cat > "$TEST_SRC" <<'EOF'
package xiangshan.backend.dispatch

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import top.DefaultConfig
import xiangshan._
import xiangshan.backend.Bundles.DynInst
import xiangshan.backend.fu.FuType
import xiangshan.backend.regfile.IntPregParams
import xiangshan.backend.rob.RobPtr
import xiangshan.frontend.BrType
import xiangshan.mem.mdp.LFSTResp
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey}

class DispatchSingleStepRedirectReuseHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val singleStep = Input(Bool())
    val redirectValid = Input(Bool())
    val inValid = Input(Bool())
    val inRobIdx = Input(new RobPtr)
    val outReqValid = Output(Bool())
    val outHasException = Output(Bool())
    val outSingleStep = Output(Bool())
    val outReady = Output(Bool())
  })

  val dut = Module(new Dispatch)

  dut.io.hartId := 0.U

  for (i <- dut.io.fromRename.indices) {
    val defaultInst = Wire(new DynInst)
    defaultInst := 0.U.asTypeOf(new DynInst)
    defaultInst.preDecodeInfo.brType := BrType.notCFI
    defaultInst.fuType := FuType.alu.U
    dut.io.fromRename(i).valid := false.B
    dut.io.fromRename(i).bits := defaultInst

    dut.io.enqRob.resp(i) := 0.U.asTypeOf(new RobPtr)
    dut.io.lfst.resp(i).valid := false.B
    dut.io.lfst.resp(i).bits := 0.U.asTypeOf(new LFSTResp)
  }

  val inputInst = Wire(new DynInst)
  inputInst := 0.U.asTypeOf(new DynInst)
  inputInst.preDecodeInfo.brType := BrType.notCFI
  inputInst.fuType := FuType.alu.U
  inputInst.robIdx := io.inRobIdx
  dut.io.fromRename(0).valid := io.inValid
  dut.io.fromRename(0).bits := inputInst

  dut.io.enqRob.canAccept := true.B
  dut.io.enqRob.isEmpty := true.B

  dut.io.toIntDq0.canAccept := true.B
  dut.io.toIntDq1.canAccept := true.B
  dut.io.toFpDq.canAccept := true.B
  dut.io.toVecDq.canAccept := true.B
  dut.io.toLsDq.canAccept := true.B

  for (i <- dut.io.intIQValidNumVec.indices) {
    dut.io.intIQValidNumVec(i) := 0.U.asTypeOf(chiselTypeOf(dut.io.intIQValidNumVec(i)))
  }
  for (i <- dut.io.fpIQValidNumVec.indices) {
    dut.io.fpIQValidNumVec(i) := 0.U.asTypeOf(chiselTypeOf(dut.io.fpIQValidNumVec(i)))
  }

  dut.io.fromIntDQ.intDQ0ValidDeq0Num := 0.U
  dut.io.fromIntDQ.intDQ0ValidDeq1Num := 0.U
  dut.io.fromIntDQ.intDQ1ValidDeq0Num := 0.U
  dut.io.fromIntDQ.intDQ1ValidDeq1Num := 0.U

  val redirect = Wire(new Redirect)
  redirect := 0.U.asTypeOf(new Redirect)
  redirect.level := RedirectLevel.flush
  redirect.robIdx := io.inRobIdx
  dut.io.redirect.valid := io.redirectValid
  dut.io.redirect.bits := redirect

  dut.io.singleStep := io.singleStep
  dut.io.robHead := 0.U.asTypeOf(new DynInst)

  for (i <- dut.io.stallReason.reason.indices) {
    dut.io.stallReason.reason(i) := 0.U
  }

  dut.io.lqCanAccept := true.B
  dut.io.sqCanAccept := true.B
  dut.io.robHeadNotReady := false.B
  dut.io.robFull := false.B

  dut.io.debugTopDown.fromRob.robTrueCommit := 0.U
  dut.io.debugTopDown.fromRob.robHeadLsIssue := false.B
  dut.io.debugTopDown.fromCore.l2MissMatch := false.B
  dut.io.debugTopDown.fromCore.l3MissMatch := false.B
  dut.io.debugTopDown.fromCore.fromMem.robHeadMissInDCache := false.B
  dut.io.debugTopDown.fromCore.fromMem.robHeadTlbReplay := false.B
  dut.io.debugTopDown.fromCore.fromMem.robHeadTlbMiss := false.B
  dut.io.debugTopDown.fromCore.fromMem.robHeadLoadVio := false.B
  dut.io.debugTopDown.fromCore.fromMem.robHeadLoadMSHR := false.B

  io.outReqValid := dut.io.enqRob.req(0).valid
  io.outHasException := dut.io.enqRob.req(0).bits.hasException
  io.outSingleStep := dut.io.enqRob.req(0).bits.singleStep
  io.outReady := dut.io.fromRename(0).ready
}

class DispatchSingleStepRedirectReuseTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "Dispatch"

  private val defaultConfig = new DefaultConfig
  implicit val config: Parameters = defaultConfig.alterPartial({
    case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy(
      intPreg = IntPregParams(
        numEntries = 64,
        numRead = Some(14),
        numWrite = Some(8),
      ),
    )
    case LogUtilsOptionsKey => LogUtilsOptions(
      enableDebug = false,
      enablePerf = false,
      fpgaPlatform = false,
    )
    case PerfCounterOptionsKey => PerfCounterOptions(
      enablePerfPrint = false,
      enablePerfDB = false,
      perfDBHartID = 0,
    )
  })

  it should "raise single-step on a reused ROB entry after a self-flush redirect" in {
    test(new DispatchSingleStepRedirectReuseHarness) { dut =>
      dut.io.inRobIdx.flag.poke(false.B)
      dut.io.inRobIdx.value.poke(1.U)
      dut.io.singleStep.poke(false.B)
      dut.io.redirectValid.poke(false.B)
      dut.io.inValid.poke(false.B)
      dut.clock.step()

      dut.io.singleStep.poke(true.B)
      dut.io.redirectValid.poke(false.B)
      dut.io.inValid.poke(true.B)
      dut.io.outReady.expect(true.B)
      dut.io.outReqValid.expect(true.B)
      dut.io.outSingleStep.expect(false.B)
      dut.io.outHasException.expect(false.B)
      dut.clock.step()

      dut.io.inValid.poke(false.B)
      dut.io.redirectValid.poke(true.B)
      dut.io.outReqValid.expect(false.B)
      dut.clock.step()

      dut.io.redirectValid.poke(false.B)
      dut.io.inValid.poke(true.B)
      dut.io.outReady.expect(true.B)
      dut.io.outReqValid.expect(true.B)
      dut.io.outSingleStep.expect(true.B)
      dut.io.outHasException.expect(true.B)
    }
  }
}
EOF

status=0

rm -rf out/mill-build

if timeout 1100s env MILL_VERSION="$MILL_VERSION" mill -i "xiangshan.test.testOnly" "$TEST_CLASS"; then
  result="PASS"
else
  status=$?
  result="FAIL"
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: ${TEST_NAME} ... ${result}"
echo "HWE_BENCH_RESULTS_END"

exit "$status"
