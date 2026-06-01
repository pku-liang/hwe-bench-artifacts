#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/mill/bin:$PATH"

if [[ -f .mill-version ]]; then
  repo_mill_version="$(tr -d ' \t\r\n' < .mill-version)"
else
  repo_mill_version="0.9.8"
fi
export MILL_VERSION="$repo_mill_version"
/usr/local/bin/install-mill-version "$MILL_VERSION"
mill_cmd="/tools/mill/bin/mill-${MILL_VERSION}"

test_file="/home/xiangshan/src/test/scala/StatusArrayStoreSetWakeupBenchTest.scala"
cat > "$test_file" <<'EOF'
package mdptest

import chipsalliance.rocketchip.config.Parameters
import chisel3._
import chisel3.util.log2Up
import chiseltest._
import chiseltest.ChiselScalatestTester
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.must.Matchers
import top.MinimalConfig
import xiangshan._
import xiangshan.backend.issue.{RSParams, StatusArray, StatusEntry}
import xiangshan.backend.rob.RobPtr
import xiangshan.mem.SqPtr

class StatusArrayStoreSetWakeHarness(implicit p: Parameters) extends Module {
  private val coreParams = p(XSCoreParamsKey)
  private val rsParams = RSParams(
    numEntries = 1,
    numEnq = 1,
    numDeq = 1,
    numSrc = 1,
    dataBits = coreParams.XLEN,
    dataIdBits = log2Up(coreParams.NRPhyRegs),
    numFastWakeup = 0,
    numWakeup = 1,
    hasFeedback = false,
    delayedRf = false,
    fixedLatency = -1,
    checkWaitBit = true,
    optBuf = false,
    exuCfg = Some(AluExeUnitCfg)
  )

  val io = IO(new Bundle {
    val enqueue = Input(Bool())
    val loadSqIdx = Input(new SqPtr)
    val waitSqIdx = Input(new SqPtr)
    val waitRobIdx = Input(new RobPtr)
    val stIssuePtr = Input(new SqPtr)
    val issueValid = Input(Bool())
    val issueSqIdx = Input(new SqPtr)
    val issueRobIdx = Input(new RobPtr)
    val canIssue = Output(Bool())
  })

  val dut = Module(new StatusArray(rsParams))

  private def assignIfPresent(record: Record, name: String, value: Data): Unit = {
    record.elements.get(name).foreach { field =>
      field := value.asUInt.asTypeOf(chiselTypeOf(field))
    }
  }

  dut.io.redirect.valid := false.B
  dut.io.redirect.bits := 0.U.asTypeOf(new Redirect)

  dut.io.wakeup(0).valid := false.B
  dut.io.wakeup(0).bits := 0.U.asTypeOf(new MicroOp)

  dut.io.issueGranted(0).valid := false.B
  dut.io.issueGranted(0).bits := 0.U

  dut.io.updateMidState := 0.U

  dut.io.deqResp(0).valid := false.B
  dut.io.deqResp(0).bits.rsMask := 0.U
  dut.io.deqResp(0).bits.success := false.B
  dut.io.deqResp(0).bits.resptype := 0.U
  dut.io.deqResp(0).bits.dataInvalidSqIdx := 0.U.asTypeOf(new SqPtr)

  dut.io.stIssuePtr := io.stIssuePtr

  for (i <- 0 until dut.io.memWaitUpdateReq.staIssue.length) {
    dut.io.memWaitUpdateReq.staIssue(i).valid := false.B
    dut.io.memWaitUpdateReq.staIssue(i).bits := 0.U.asTypeOf(new ExuInput)
    dut.io.memWaitUpdateReq.stdIssue(i).valid := false.B
    dut.io.memWaitUpdateReq.stdIssue(i).bits := 0.U.asTypeOf(new ExuInput)
  }

  dut.io.memWaitUpdateReq.staIssue(0).valid := io.issueValid
  dut.io.memWaitUpdateReq.staIssue(0).bits.uop.sqIdx := io.issueSqIdx
  dut.io.memWaitUpdateReq.staIssue(0).bits.uop.robIdx := io.issueRobIdx

  val entry = WireInit(0.U.asTypeOf(new StatusEntry(rsParams)))
  entry.valid := true.B
  entry.scheduled := false.B
  entry.blocked := true.B
  entry.credit := 0.U
  entry.srcState(0) := true.B
  entry.midState := false.B
  entry.psrc(0) := 0.U
  entry.srcType(0) := SrcType.reg
  entry.robIdx := 0.U.asTypeOf(new RobPtr)
  entry.waitForSqIdx := io.waitSqIdx
  assignIfPresent(entry, "waitForRobIdx", io.waitRobIdx)
  entry.waitForStoreData := false.B
  entry.strictWait := false.B
  entry.sqIdx := io.loadSqIdx
  entry.isFirstIssue := true.B

  dut.io.update(0).enable := io.enqueue
  dut.io.update(0).addr := 1.U
  dut.io.update(0).data := entry

  io.canIssue := dut.io.canIssue(0)
}

class StatusArrayStoreSetWakeupBenchTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "StatusArray"

  it should "wake a blocked load when the matching store issue arrives" in {
    implicit val p: Parameters = new MinimalConfig(1).alter((site, here, up) => {
      case XSCoreParamsKey => up(XSTileKey).head
    })

    test(new StatusArrayStoreSetWakeHarness) { dut =>
      dut.io.enqueue.poke(false.B)
      dut.io.issueValid.poke(false.B)
      dut.io.stIssuePtr.flag.poke(false.B)
      dut.io.stIssuePtr.value.poke(0.U)
      dut.io.loadSqIdx.flag.poke(false.B)
      dut.io.loadSqIdx.value.poke(3.U)
      dut.io.waitSqIdx.flag.poke(false.B)
      dut.io.waitSqIdx.value.poke(2.U)
      dut.io.waitRobIdx.flag.poke(false.B)
      dut.io.waitRobIdx.value.poke(1.U)
      dut.io.issueSqIdx.flag.poke(false.B)
      dut.io.issueSqIdx.value.poke(0.U)
      dut.io.issueRobIdx.flag.poke(false.B)
      dut.io.issueRobIdx.value.poke(0.U)

      dut.clock.step()

      dut.io.enqueue.poke(true.B)
      dut.clock.step()

      dut.io.enqueue.poke(false.B)
      dut.io.canIssue.expect(false.B)

      dut.io.issueSqIdx.value.poke(1.U)
      dut.io.issueRobIdx.value.poke(1.U)
      dut.io.issueValid.poke(true.B)
      dut.clock.step()

      dut.io.issueValid.poke(false.B)
      dut.io.canIssue.expect(true.B)
    }
  }
}
EOF

set +e
timeout 1200 env JAVA_HOME="$JAVA_HOME" PATH="$PATH" MILL_VERSION="$MILL_VERSION" \
  "$mill_cmd" -i XiangShan.test.testOnly mdptest.StatusArrayStoreSetWakeupBenchTest \
  2>&1 | tee /home/xiangshan/statusarray_store_set_wakeup.log
test_status=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ $test_status -eq 0 ]]; then
  echo "TEST: statusarray_store_set_wakeup ... PASS"
else
  echo "TEST: statusarray_store_set_wakeup ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$test_status"
