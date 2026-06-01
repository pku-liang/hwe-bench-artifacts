#!/bin/bash
set -u

cd /home/xiangshan || exit 2

test_file="src/test/scala/xiangshan/backend/SchedulerFastWakeupValidTest.scala"
mkdir -p "$(dirname "$test_file")"
cat > "$test_file" <<'EOF'
package xiangshan.backend

import chisel3._
import chiseltest._
import freechips.rocketchip.diplomacy.LazyModule
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import xiangshan._

class SchedulerFastWakeupHarness(implicit p: chipsalliance.rocketchip.config.Parameters) extends Module {
  val io = IO(new Bundle {
    val preloadValid = Input(Bool())
    val preloadData = Input(UInt(64.W))
    val dispatchValid = Input(Bool())
    val invalidWakeupValid = Input(Bool())
    val invalidWakeupData = Input(UInt(64.W))
    val issueValid = Output(Bool())
    val issueSrc0 = Output(UInt(64.W))
  })

  private val schedulerNode = LazyModule(new Scheduler(
    configs = Seq((FmiscExeUnitCfg, 1, Seq.empty, Seq.empty)),
    dpPorts = Seq(Seq((0, 0))),
    intRfWbPorts = Seq.empty,
    fpRfWbPorts = Seq(Seq(FmiscExeUnitCfg)),
    outFastPorts = Seq(Seq(0)),
    outIntRfReadPorts = 0,
    outFpRfReadPorts = 0,
    hasIntRf = false,
    hasFpRf = true
  ))
  private val dut = Module(schedulerNode.module)
  private val readPreg = 1.U(dut.io.in(0).bits.psrc(0).getWidth.W)

  dut.io.redirect.valid := false.B
  dut.io.redirect.bits := 0.U.asTypeOf(dut.io.redirect.bits.cloneType)
  dut.io.allocPregs.foreach(_ := 0.U.asTypeOf(new ResetPregStateReq))
  dut.io.in.foreach { in =>
    in.valid := false.B
    in.bits := 0.U.asTypeOf(in.bits.cloneType)
  }
  dut.io.issue.foreach(_.ready := true.B)
  dut.io.writeback.foreach { wb =>
    wb.valid := false.B
    wb.bits := 0.U.asTypeOf(wb.bits.cloneType)
  }
  dut.io.fastUopIn.foreach { in =>
    in.valid := false.B
    in.bits := 0.U.asTypeOf(in.bits.cloneType)
  }
  dut.io.extra.jumpPc := 0.U
  dut.io.extra.jalr_target := 0.U
  dut.io.extra.stIssuePtr := 0.U.asTypeOf(dut.io.extra.stIssuePtr.cloneType)
  dut.io.extra.lcommit := 0.U
  dut.io.extra.scommit := 0.U
  dut.io.extra.lqCancelCnt := 0.U
  dut.io.extra.sqCancelCnt := 0.U
  dut.io.extra.memWaitUpdateReq := 0.U.asTypeOf(dut.io.extra.memWaitUpdateReq.cloneType)
  dut.io.extra.debug_int_rat.foreach(_ := 0.U)
  dut.io.extra.debug_fp_rat.foreach(_ := 0.U)
  dut.io.extra.robDeqPtr := 0.U.asTypeOf(dut.io.extra.robDeqPtr.cloneType)
  dut.io.hartId := 0.U

  dut.io.in(0).valid := io.dispatchValid
  dut.io.in(0).bits.ctrl.fuType := FuType.fmisc
  dut.io.in(0).bits.ctrl.srcType(0) := SrcType.fp
  dut.io.in(0).bits.ctrl.srcType(1) := SrcType.imm
  dut.io.in(0).bits.ctrl.srcType(2) := SrcType.imm
  dut.io.in(0).bits.srcState(0) := SrcState.rdy
  dut.io.in(0).bits.srcState(1) := SrcState.rdy
  dut.io.in(0).bits.srcState(2) := SrcState.rdy
  dut.io.in(0).bits.psrc(0) := readPreg
  dut.io.in(0).bits.ctrl.fpWen := true.B

  dut.io.fastUopIn(0).valid := io.invalidWakeupValid
  dut.io.fastUopIn(0).bits.pdest := readPreg
  dut.io.fastUopIn(0).bits.ctrl.fpWen := true.B

  dut.io.writeback(0).valid := io.preloadValid
  dut.io.writeback(0).bits.uop.pdest := readPreg
  dut.io.writeback(0).bits.uop.ctrl.fpWen := true.B
  dut.io.writeback(0).bits.data := Mux(io.preloadValid, io.preloadData, io.invalidWakeupData)

  io.issueValid := dut.io.issue(0).valid
  io.issueSrc0 := dut.io.issue(0).bits.src(0)
}

class SchedulerFastWakeupValidTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "Scheduler fast wakeup bypass"

  val defaultConfig = new top.DefaultConfig
  implicit val config = defaultConfig.alterPartial({
    case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy(IssQueSize = 4)
  })

  it should "not bypass invalid writeback data over a ready source" in {
    test(new SchedulerFastWakeupHarness) { dut =>
      val goodData = BigInt("1122334455667788", 16)
      val badData = BigInt("deadbeefcafef00d", 16)

      dut.io.preloadValid.poke(false.B)
      dut.io.preloadData.poke(0.U)
      dut.io.dispatchValid.poke(false.B)
      dut.io.invalidWakeupValid.poke(false.B)
      dut.io.invalidWakeupData.poke(0.U)
      dut.clock.step()

      dut.io.preloadValid.poke(true.B)
      dut.io.preloadData.poke(goodData.U(64.W))
      dut.clock.step()

      dut.io.preloadValid.poke(false.B)
      dut.io.dispatchValid.poke(true.B)
      dut.io.invalidWakeupValid.poke(true.B)
      dut.io.invalidWakeupData.poke(badData.U(64.W))

      var seenIssue = false
      for (_ <- 0 until 8) {
        if (dut.io.issueValid.peek().litToBoolean) {
          seenIssue = true
          dut.io.issueSrc0.expect(goodData.U(64.W))
        }
        dut.clock.step()
        dut.io.dispatchValid.poke(false.B)
        dut.io.invalidWakeupValid.poke(true.B)
        dut.io.invalidWakeupData.poke(badData.U(64.W))
      }

      seenIssue shouldBe true
    }
  }
}
EOF

status=0
mill_version=""
mill_bin=""

echo "HWE_BENCH_RESULTS_START"

if [[ ! -f .mill-version ]]; then
  echo "TEST: scheduler_fast_wakeup_valid ... FAIL"
  status=1
else
  mill_version="$(tr -d ' \t\r\n' < .mill-version)"
  unset MILL_VERSION
  if ! /usr/local/bin/install-mill-version "$mill_version" >/dev/null 2>&1; then
    echo "TEST: scheduler_fast_wakeup_valid ... FAIL"
    status=1
  else
    mill_bin="/tools/mill/bin/mill-$mill_version"
    if [[ ! -x "$mill_bin" ]]; then
      echo "TEST: scheduler_fast_wakeup_valid ... FAIL"
      status=1
    elif "$mill_bin" -i XiangShan.test.testOnly xiangshan.backend.SchedulerFastWakeupValidTest; then
      echo "TEST: scheduler_fast_wakeup_valid ... PASS"
      status=0
    else
      echo "TEST: scheduler_fast_wakeup_valid ... FAIL"
      status=1
    fi
  fi
fi

echo "HWE_BENCH_RESULTS_END"
exit "$status"
