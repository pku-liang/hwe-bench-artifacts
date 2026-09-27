#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export MILL_VERSION="$(cat .mill-version)"
export MILL_NO_SERVER=1

TEST_NAME="ifu_mmio_itlb_handshake"
TEST_CLASS="xiangshan.frontend.IFUMMIOITLBHandshakeTest"
TEST_FILE="src/test/scala/xiangshan/frontend/IFUMMIOITLBHandshakeTest.scala"

mkdir -p "$(dirname "$TEST_FILE")"
rm -rf out

cat > "$TEST_FILE" <<'SCALA'
package xiangshan.frontend

import chisel3._
import chisel3.util._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey}
import xiangshan._
import xiangshan.frontend.icache.HasICacheParameters

class IFUMMIOITLBHandshakeHarness(implicit val p: Parameters)
  extends Module
    with HasXSParameter
    with HasICacheParameters {
  val io = IO(new Bundle {
    val done = Output(Bool())
    val resendAddr = Output(UInt(PAddrBits.W))
    val expectedAddr = Output(UInt(PAddrBits.W))
  })

  private def zeroOf[T <: Data](target: T): T = 0.U.asTypeOf(chiselTypeOf(target))

  val ifu = Module(new NewIFU)

  val startVaddr = "h80000006".U(VAddrBits.W)
  val nextLineStart = Cat(startVaddr(VAddrBits - 1, blockOffBits) + 1.U, 0.U(blockOffBits.W))
  val firstPaddr = "h00001006".U(PAddrBits.W)
  val expectedResendAddr = "h00002008".U(PAddrBits.W)
  val mmioInsn = "h00000013".U(32.W)

  val ftqReqFired = RegInit(false.B)
  val icacheRespActive = RegInit(false.B)
  val uncacheReqCount = RegInit(0.U(2.W))
  val tlbReqSeen = RegInit(false.B)
  val done = RegInit(false.B)
  val observedResendAddr = RegInit(0.U(PAddrBits.W))

  val ftqReqBits = WireDefault(zeroOf(ifu.io.ftqInter.fromFtq.req.bits))
  ftqReqBits.startAddr := startVaddr
  ftqReqBits.nextlineStart := nextLineStart
  ftqReqBits.nextStartAddr := startVaddr + 4.U
  ifu.io.ftqInter.fromFtq.req.valid := !ftqReqFired
  ifu.io.ftqInter.fromFtq.req.bits := ftqReqBits

  ifu.io.ftqInter.fromFtq.redirect.valid := false.B
  ifu.io.ftqInter.fromFtq.redirect.bits := zeroOf(ifu.io.ftqInter.fromFtq.redirect.bits)
  ifu.io.ftqInter.fromFtq.topdown_redirect.valid := false.B
  ifu.io.ftqInter.fromFtq.topdown_redirect.bits := zeroOf(ifu.io.ftqInter.fromFtq.topdown_redirect.bits)
  ifu.io.ftqInter.fromFtq.flushFromBpu.s2.valid := false.B
  ifu.io.ftqInter.fromFtq.flushFromBpu.s2.bits := zeroOf(ifu.io.ftqInter.fromFtq.flushFromBpu.s2.bits)
  ifu.io.ftqInter.fromFtq.flushFromBpu.s3.valid := false.B
  ifu.io.ftqInter.fromFtq.flushFromBpu.s3.bits := zeroOf(ifu.io.ftqInter.fromFtq.flushFromBpu.s3.bits)

  ifu.io.icacheInter.icacheReady := true.B
  ifu.io.icacheInter.topdownIcacheMiss := false.B
  ifu.io.icacheInter.topdownItlbMiss := false.B
  ifu.io.icachePerfInfo := zeroOf(ifu.io.icachePerfInfo)

  val icacheRespBits = WireDefault(zeroOf(ifu.io.icacheInter.resp(0).bits))
  icacheRespBits.vaddr := startVaddr
  icacheRespBits.paddr := firstPaddr
  icacheRespBits.gpaddr := 0.U
  icacheRespBits.tlbExcp.mmio := true.B
  ifu.io.icacheInter.resp(0).valid := icacheRespActive
  ifu.io.icacheInter.resp(0).bits := icacheRespBits
  for (i <- 1 until ifu.io.icacheInter.resp.length) {
    ifu.io.icacheInter.resp(i).valid := false.B
    ifu.io.icacheInter.resp(i).bits := zeroOf(ifu.io.icacheInter.resp(i).bits)
  }

  ifu.io.toIbuffer.ready := true.B
  ifu.io.frontendTrigger := zeroOf(ifu.io.frontendTrigger)
  for (commit <- ifu.io.rob_commits) {
    commit.valid := false.B
    commit.bits := zeroOf(commit.bits)
  }

  ifu.io.mmioCommitRead.mmioLastCommit := true.B

  ifu.io.uncacheInter.toUncache.ready := true.B
  val firstUncacheReqFire = ifu.io.uncacheInter.toUncache.fire && uncacheReqCount === 0.U
  val secondUncacheReqFire = ifu.io.uncacheInter.toUncache.fire && uncacheReqCount === 1.U
  when(ifu.io.uncacheInter.toUncache.fire) {
    uncacheReqCount := uncacheReqCount + 1.U
  }

  val firstUncacheRespValid = RegNext(firstUncacheReqFire, init = false.B)
  val uncacheRespBits = WireDefault(zeroOf(ifu.io.uncacheInter.fromUncache.bits))
  uncacheRespBits.data := mmioInsn
  ifu.io.uncacheInter.fromUncache.valid := firstUncacheRespValid
  ifu.io.uncacheInter.fromUncache.bits := uncacheRespBits

  ifu.io.iTLBInter.req.ready := true.B
  val firstTlbReqFire = ifu.io.iTLBInter.req.fire && !tlbReqSeen
  when(firstTlbReqFire) {
    tlbReqSeen := true.B
  }
  val delayedTlbRespValid = RegNext(RegNext(firstTlbReqFire, init = false.B), init = false.B)
  val tlbRespBits = WireDefault(zeroOf(ifu.io.iTLBInter.resp.bits))
  tlbRespBits.miss := false.B
  when(delayedTlbRespValid) {
    tlbRespBits.paddr(0) := expectedResendAddr
  }
  ifu.io.iTLBInter.resp.valid := delayedTlbRespValid
  ifu.io.iTLBInter.resp.bits := tlbRespBits

  val pmpRespBits = WireDefault(zeroOf(ifu.io.pmp.resp))
  pmpRespBits.mmio := true.B
  ifu.io.pmp.resp := pmpRespBits

  when(ifu.io.ftqInter.fromFtq.req.fire) {
    ftqReqFired := true.B
    icacheRespActive := true.B
  }
  when(firstUncacheReqFire) {
    icacheRespActive := false.B
  }
  when(secondUncacheReqFire) {
    observedResendAddr := ifu.io.uncacheInter.toUncache.bits.addr
    done := true.B
  }

  io.done := done
  io.resendAddr := observedResendAddr
  io.expectedAddr := expectedResendAddr
}

class IFUMMIOITLBHandshakeTest extends XSTester {
  override implicit val config: Parameters = defaultConfig.alterPartial({
    case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy()
    case LogUtilsOptionsKey => LogUtilsOptions(
      enableDebug = false,
      enablePerf = false,
      fpgaPlatform = false
    )
    case PerfCounterOptionsKey => PerfCounterOptions(
      enablePerfPrint = false,
      enablePerfDB = false,
      perfDBHartID = 0
    )
  })

  behavior of "IFU MMIO resend path"

  it should "wait for a valid itlb response before resending mmio fetch" in {
    test(new IFUMMIOITLBHandshakeHarness).withAnnotations(testAnnos) { c =>
      var cycles = 0
      while (cycles < 120 && !c.io.done.peek().litToBoolean) {
        c.clock.step()
        cycles += 1
      }

      c.io.done.expect(true.B)
      val expected = c.io.expectedAddr.peek().litValue
      val observed = c.io.resendAddr.peek().litValue
      observed should be(expected)
    }
  }
}
SCALA

status=0

echo "HWE_BENCH_RESULTS_START"
if timeout 1200s mill -i "xiangshan.test.testOnly" "$TEST_CLASS"; then
  echo "TEST: $TEST_NAME ... PASS"
else
  status=$?
  echo "TEST: $TEST_NAME ... FAIL"
  if [ "$status" -eq 124 ]; then
    echo "Timed out after 1200 seconds" >&2
  fi
fi
echo "HWE_BENCH_RESULTS_END"

if [ "$status" -eq 0 ]; then
  exit 0
fi

exit 1
