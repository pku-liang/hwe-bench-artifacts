#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export MILL_VERSION="$(cat .mill-version)"

TEST_NAME="ifu_cross_page_mmio"
TEST_CLASS="xiangshan.frontend.IfuCrossPageMmioTest"
TEST_FILE="src/test/scala/xiangshan/frontend/IfuCrossPageMmioTest.scala"

cleanup() {
  rm -f "$TEST_FILE"
}

trap cleanup EXIT

cat > "$TEST_FILE" <<'EOF'
package xiangshan.frontend

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.must.Matchers
import top.DefaultConfig
import utility.{Constantin, LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.{DebugOptionsKey, HasXSParameter, XSCoreParameters, XSCoreParamsKey}
import xiangshan.cache.mmu.Pbmt

class IfuCrossPageMmioHarness(implicit val p: Parameters) extends Module with HasXSParameter {
  val io = IO(new Bundle {
    val issueReq = Input(Bool())
    val issueIcacheResp = Input(Bool())
    val issueUncacheResp = Input(Bool())
    val uncacheReqValid = Output(Bool())
    val uncacheReqAddr = Output(UInt(PAddrBits.W))
    val tlbReqValid = Output(Bool())
    val ibufferValid = Output(Bool())
    val ibufferException0 = Output(UInt(ExceptionType.width.W))
  })

  val dut = Module(new NewIFU)

  val startAddr = "h00000ffe".U(VAddrBits.W)
  val nextlineStart = "h00001000".U(VAddrBits.W)
  val nextStartAddr = "h00001002".U(VAddrBits.W)
  val icacheData = (((BigInt(3) << (31 * 16)) | BigInt(0x1234))).U(dut.io.icacheInter.resp.bits.data.getWidth.W)

  dut.io.ftqInter.fromFtq.req.valid := false.B
  dut.io.ftqInter.fromFtq.req.bits := 0.U.asTypeOf(dut.io.ftqInter.fromFtq.req.bits)
  dut.io.ftqInter.fromFtq.redirect := 0.U.asTypeOf(dut.io.ftqInter.fromFtq.redirect)
  dut.io.ftqInter.fromFtq.topdown_redirect := 0.U.asTypeOf(dut.io.ftqInter.fromFtq.topdown_redirect)
  dut.io.ftqInter.fromFtq.flushFromBpu := 0.U.asTypeOf(dut.io.ftqInter.fromFtq.flushFromBpu)

  dut.io.icacheInter.icacheReady := true.B
  dut.io.icacheInter.resp.valid := false.B
  dut.io.icacheInter.resp.bits := 0.U.asTypeOf(dut.io.icacheInter.resp.bits)
  dut.io.icacheInter.topdownIcacheMiss := false.B
  dut.io.icacheInter.topdownItlbMiss := false.B
  dut.io.icachePerfInfo := 0.U.asTypeOf(dut.io.icachePerfInfo)

  dut.io.toIbuffer.ready := true.B
  dut.io.uncacheInter.toUncache.ready := true.B
  dut.io.uncacheInter.fromUncache.valid := false.B
  dut.io.uncacheInter.fromUncache.bits := 0.U.asTypeOf(dut.io.uncacheInter.fromUncache.bits)

  dut.io.frontendTrigger := 0.U.asTypeOf(dut.io.frontendTrigger)
  dut.io.rob_commits := 0.U.asTypeOf(dut.io.rob_commits)

  dut.io.iTLBInter.req.ready := true.B
  dut.io.iTLBInter.resp.valid := false.B
  dut.io.iTLBInter.resp.bits := 0.U.asTypeOf(dut.io.iTLBInter.resp.bits)

  dut.io.pmp.resp := 0.U.asTypeOf(dut.io.pmp.resp)
  dut.io.mmioCommitRead.mmioLastCommit := false.B
  dut.io.csr_fsIsOff := false.B

  when(io.issueReq) {
    dut.io.ftqInter.fromFtq.req.valid := true.B
    dut.io.ftqInter.fromFtq.req.bits.startAddr := startAddr
    dut.io.ftqInter.fromFtq.req.bits.nextlineStart := nextlineStart
    dut.io.ftqInter.fromFtq.req.bits.nextStartAddr := nextStartAddr
  }

  when(io.issueIcacheResp) {
    dut.io.icacheInter.resp.valid := true.B
    dut.io.icacheInter.resp.bits.doubleline := true.B
    dut.io.icacheInter.resp.bits.vaddr(0) := startAddr
    dut.io.icacheInter.resp.bits.vaddr(1) := nextlineStart
    dut.io.icacheInter.resp.bits.data := icacheData
    dut.io.icacheInter.resp.bits.paddr(0) := startAddr
    dut.io.icacheInter.resp.bits.paddr(1) := nextlineStart
    dut.io.icacheInter.resp.bits.exception(0) := ExceptionType.none
    dut.io.icacheInter.resp.bits.exception(1) := ExceptionType.af
    dut.io.icacheInter.resp.bits.pmp_mmio(0) := true.B
    dut.io.icacheInter.resp.bits.pmp_mmio(1) := true.B
    dut.io.icacheInter.resp.bits.itlb_pbmt(0) := Pbmt.pma
    dut.io.icacheInter.resp.bits.itlb_pbmt(1) := Pbmt.pma
  }

  when(io.issueUncacheResp) {
    dut.io.uncacheInter.fromUncache.valid := true.B
    dut.io.uncacheInter.fromUncache.bits.data := "h12340003".U
    dut.io.uncacheInter.fromUncache.bits.corrupt := false.B
  }

  io.uncacheReqValid := dut.io.uncacheInter.toUncache.valid
  io.uncacheReqAddr := dut.io.uncacheInter.toUncache.bits.addr
  io.tlbReqValid := dut.io.iTLBInter.req.valid
  io.ibufferValid := dut.io.toIbuffer.valid
  io.ibufferException0 := dut.io.toIbuffer.bits.exceptionType(0)
}

class IfuCrossPageMmioTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  implicit val defaultConfig: Parameters = (new DefaultConfig).alterPartial {
    case XSCoreParamsKey => XSCoreParameters()
  }.alter((site, here, up) => {
    case LogUtilsOptionsKey => LogUtilsOptions(
      here(DebugOptionsKey).EnableDebug,
      here(DebugOptionsKey).EnablePerfDebug,
      here(DebugOptionsKey).FPGAPlatform,
      here(DebugOptionsKey).EnableXMR
    )
    case PerfCounterOptionsKey => PerfCounterOptions(
      false,
      false,
      XSPerfLevel.VERBOSE,
      0
    )
  })

  behavior of "NewIFU"
  it should "fetch the first uncached half and report access fault without resend" in {
    Constantin.init(false)
    test(new IfuCrossPageMmioHarness).withAnnotations(Seq(VerilatorBackendAnnotation)) { m =>
      def waitFor(signal: Bool, maxCycles: Int): Boolean = {
        var seen = signal.peek().litToBoolean
        var cycles = 0
        while (!seen && cycles < maxCycles) {
          m.clock.step()
          seen = signal.peek().litToBoolean
          cycles += 1
        }
        seen
      }

      m.io.issueReq.poke(false.B)
      m.io.issueIcacheResp.poke(false.B)
      m.io.issueUncacheResp.poke(false.B)
      m.clock.step()

      m.io.issueReq.poke(true.B)
      m.io.issueIcacheResp.poke(true.B)
      m.clock.step()
      m.io.issueReq.poke(false.B)

      assert(waitFor(m.io.uncacheReqValid, 10), "IFU never issued the initial uncached fetch request")
      m.io.uncacheReqAddr.expect("h00000ffe".U)

      m.io.issueIcacheResp.poke(false.B)
      m.clock.step()

      m.io.issueUncacheResp.poke(true.B)
      m.clock.step()
      m.io.issueUncacheResp.poke(false.B)

      var sawAccessFault = false
      for (_ <- 0 until 4) {
        m.io.tlbReqValid.expect(false.B)
        if (m.io.ibufferValid.peek().litToBoolean && m.io.ibufferException0.peek().litValue == ExceptionType.af.litValue) {
          sawAccessFault = true
        }
        m.clock.step()
      }

      assert(sawAccessFault, "IFU did not surface the cross-page access fault after the uncached fetch")
    }
  }
}
EOF

echo "HWE_BENCH_RESULTS_START"
if timeout 1100 mill -i xiangshan.test.testOnly "$TEST_CLASS"; then
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  echo "TEST: $TEST_NAME ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi
