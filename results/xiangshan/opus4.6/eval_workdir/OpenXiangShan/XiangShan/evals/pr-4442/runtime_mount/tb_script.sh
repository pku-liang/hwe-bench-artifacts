#!/bin/bash

set -u

cd /home/xiangshan || exit 1

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"

VERILATOR_SHIM_ROOT=/home/xiangshan/.hwe-verilator
rm -rf "$VERILATOR_SHIM_ROOT"
mkdir -p "$VERILATOR_SHIM_ROOT/bin"
# Copy the launcher instead of symlinking it so FindBin keeps the shim prefix.
cp /tools/verilator/bin/verilator "$VERILATOR_SHIM_ROOT/bin/verilator"
chmod +x "$VERILATOR_SHIM_ROOT/bin/verilator"
ln -sf /tools/verilator/bin/verilator_bin "$VERILATOR_SHIM_ROOT/bin/verilator_bin"
ln -sf /tools/verilator/share/verilator/bin/verilator_includer "$VERILATOR_SHIM_ROOT/bin/verilator_includer"
ln -sfn /tools/verilator/share/verilator/include "$VERILATOR_SHIM_ROOT/include"
export VERILATOR_ROOT="$VERILATOR_SHIM_ROOT"
export PATH="$VERILATOR_ROOT/bin:$PATH"

if [ -f .mill-version ]; then
  export MILL_VERSION="$(cat .mill-version)"
fi

if [ -z "${JAVA_HOME:-}" ] && [ -d /usr/lib/jvm/java-11-openjdk-amd64 ]; then
  export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
fi

if [ -n "${JAVA_HOME:-}" ]; then
  export PATH="$JAVA_HOME/bin:$PATH"
fi

TEST_NAME="loadunit_page_fault_uncache"
TEST_FILE="src/test/scala/xiangshan/LoadUnitPageFaultUncacheTest.scala"

mkdir -p "$(dirname "$TEST_FILE")"
cat > "$TEST_FILE" <<'SCALAEOF'
package xiangshan

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.matchers.should.Matchers
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.backend.fu.FuType
import xiangshan.cache._
import xiangshan.cache.mmu._
import xiangshan.mem.LoadUnit
import xiangshan.mem.Bundles._

class LoadUnitPageFaultWrapper(useMisalignInput: Boolean)(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val requestSeen = Output(Bool())
    val pageFaultSeen = Output(Bool())
    val accessFaultSeen = Output(Bool())
    val lsqPageFaultSeen = Output(Bool())
    val lsqAccessFaultSeen = Output(Bool())
    val killSeen = Output(Bool())
  })

  val dut = Module(new LoadUnit)

  def zeroOf[T <: Data](x: T): T = 0.U.asTypeOf(chiselTypeOf(x))

  def tieForwardQuery(q: LoadForwardQueryIO): Unit = {
    q.forwardMaskFast.foreach(_ := false.B)
    q.forwardMask.foreach(_ := false.B)
    q.forwardData.foreach(_ := 0.U)
    q.dataInvalid := false.B
    q.matchInvalid := false.B
    q.addrInvalid := false.B
  }

  def tiePipeForwardQuery(q: PipeLoadForwardQueryIO): Unit = {
    tieForwardQuery(q)
    q.dataInvalidFast := false.B
    q.dataInvalidSqIdx := zeroOf(q.dataInvalidSqIdx)
    q.addrInvalidSqIdx := zeroOf(q.addrInvalidSqIdx)
  }

  val issued = RegInit(false.B)
  val requestFire = dut.io.ldin.fire || dut.io.misalign_ldin.fire
  when (requestFire) {
    issued := true.B
  }

  dut.io.redirect.valid := false.B
  dut.io.redirect.bits := zeroOf(dut.io.redirect.bits)
  dut.io.csrCtrl := zeroOf(dut.io.csrCtrl)

  dut.io.ldin.valid := !issued && (if (useMisalignInput) false.B else true.B)
  dut.io.ldin.bits := zeroOf(dut.io.ldin.bits)
  dut.io.ldin.bits.src(0) := "h1000".U
  dut.io.ldin.bits.uop.pc := "h80000000".U
  dut.io.ldin.bits.uop.fuType := FuType.ldu.U
  dut.io.ldin.bits.uop.fuOpType := LSUOpType.ld
  dut.io.ldin.bits.uop.rfWen := true.B
  dut.io.ldin.bits.uop.pdest := 1.U
  dut.io.ldin.bits.isFirstIssue := true.B
  dut.io.ldout.ready := true.B

  dut.io.vecldin.valid := false.B
  dut.io.vecldin.bits := zeroOf(dut.io.vecldin.bits)
  dut.io.vecldout.ready := true.B

  dut.io.misalign_ldin.valid := !issued && (if (useMisalignInput) true.B else false.B)
  dut.io.misalign_ldin.bits := zeroOf(dut.io.misalign_ldin.bits)
  dut.io.misalign_ldin.bits.vaddr := "h1000".U
  dut.io.misalign_ldin.bits.fullva := "h1000".U
  dut.io.misalign_ldin.bits.mask := "hff".U
  dut.io.misalign_ldin.bits.uop.pc := "h80000000".U
  dut.io.misalign_ldin.bits.uop.fuType := FuType.ldu.U
  dut.io.misalign_ldin.bits.uop.fuOpType := LSUOpType.ld
  dut.io.misalign_ldin.bits.uop.rfWen := true.B
  dut.io.misalign_ldin.bits.uop.pdest := 1.U
  dut.io.misalign_ldin.bits.uop.exceptionVec(ExceptionNO.loadPageFault) := true.B
  dut.io.misalign_ldin.bits.isFrmMisAlignBuf := true.B
  dut.io.misalign_ldin.bits.isFinalSplit := true.B
  dut.io.misalign_ldin.bits.misalignNeedWakeUp := false.B

  dut.io.tlb.req.ready := true.B
  dut.io.tlb.resp.valid := true.B
  dut.io.tlb.resp.bits := zeroOf(dut.io.tlb.resp.bits)
  dut.io.tlb.resp.bits.paddr(0) := "h2000".U
  dut.io.tlb.resp.bits.paddr(1) := "h2000".U
  dut.io.tlb.resp.bits.pbmt(0) := Pbmt.pma
  dut.io.tlb.resp.bits.pbmt(1) := Pbmt.pma
  dut.io.tlb.resp.bits.gpaddr(0) := "h2000".U
  dut.io.tlb.resp.bits.gpaddr(1) := "h2000".U
  dut.io.tlb.resp.bits.excp(0).pf.ld := true.B

  dut.io.pmp := zeroOf(dut.io.pmp)
  dut.io.pmp.mmio := true.B

  dut.io.dcache.req.ready := true.B
  dut.io.dcache.resp.valid := false.B
  dut.io.dcache.resp.bits := zeroOf(dut.io.dcache.resp.bits)
  dut.io.dcache.s1_disable_fast_wakeup := false.B
  dut.io.dcache.s2_hit := false.B
  dut.io.dcache.s2_first_hit := false.B
  dut.io.dcache.s2_bank_conflict := false.B
  dut.io.dcache.s2_wpu_pred_fail := false.B
  dut.io.dcache.s2_mq_nack := false.B
  dut.io.dcache.debug_s1_hit_way := 0.U
  dut.io.dcache.debug_s2_pred_way_num := 0.U
  dut.io.dcache.debug_s2_dm_way_num := 0.U
  dut.io.dcache.debug_s2_real_way_num := 0.U

  tieForwardQuery(dut.io.sbuffer)
  tieForwardQuery(dut.io.ubuffer)
  tiePipeForwardQuery(dut.io.lsq.forward)

  dut.io.lsq.ldin.ready := true.B
  dut.io.lsq.uncache.valid := false.B
  dut.io.lsq.uncache.bits := zeroOf(dut.io.lsq.uncache.bits)
  dut.io.lsq.ld_raw_data := zeroOf(dut.io.lsq.ld_raw_data)
  dut.io.lsq.nc_ldin.valid := false.B
  dut.io.lsq.nc_ldin.bits := zeroOf(dut.io.lsq.nc_ldin.bits)
  dut.io.lsq.stld_nuke_query.req.ready := true.B
  dut.io.lsq.stld_nuke_query.resp.valid := false.B
  dut.io.lsq.stld_nuke_query.resp.bits := zeroOf(dut.io.lsq.stld_nuke_query.resp.bits)
  dut.io.lsq.ldld_nuke_query.req.ready := true.B
  dut.io.lsq.ldld_nuke_query.resp.valid := false.B
  dut.io.lsq.ldld_nuke_query.resp.bits := zeroOf(dut.io.lsq.ldld_nuke_query.resp.bits)
  dut.io.lsq.lqDeqPtr := zeroOf(dut.io.lsq.lqDeqPtr)

  dut.io.tl_d_channel := zeroOf(dut.io.tl_d_channel)
  dut.io.forward_mshr.forward_mshr := false.B
  dut.io.forward_mshr.forwardData.foreach(_ := 0.U)
  dut.io.forward_mshr.forward_result_valid := false.B
  dut.io.forward_mshr.corrupt := false.B
  dut.io.l2_hint := zeroOf(dut.io.l2_hint)
  dut.io.tlb_hint := zeroOf(dut.io.tlb_hint)
  dut.io.fromCsrTrigger := zeroOf(dut.io.fromCsrTrigger)

  dut.io.prefetch_req.valid := false.B
  dut.io.prefetch_req.bits := zeroOf(dut.io.prefetch_req.bits)

  dut.io.l2l_fwd_in.valid := false.B
  dut.io.l2l_fwd_in.data := 0.U
  dut.io.l2l_fwd_in.dly_ld_err := false.B

  dut.io.ld_fast_match := false.B
  dut.io.ld_fast_fuOpType := 0.U
  dut.io.ld_fast_imm := 0.U

  dut.io.stld_nuke_query.foreach { q =>
    q.valid := false.B
    q.bits := zeroOf(q.bits)
  }

  dut.io.replay.valid := false.B
  dut.io.replay.bits := zeroOf(dut.io.replay.bits)
  dut.io.lq_rep_full := false.B

  dut.io.fast_rep_in.valid := false.B
  dut.io.fast_rep_in.bits := zeroOf(dut.io.fast_rep_in.bits)
  dut.io.fast_rep_out.ready := true.B

  dut.io.misalign_buf.ready := true.B
  dut.io.misalign_allow_spec := true.B
  dut.io.correctMissTrain := false.B

  val observeKill = RegNext(RegNext(requestFire, false.B), false.B)
  val requestSeen = RegInit(false.B)
  val pageFaultSeen = RegInit(false.B)
  val accessFaultSeen = RegInit(false.B)
  val lsqPageFaultSeen = RegInit(false.B)
  val lsqAccessFaultSeen = RegInit(false.B)
  val killSeen = RegInit(false.B)

  requestSeen := requestSeen || requestFire
  pageFaultSeen := pageFaultSeen || (dut.io.ldout.valid && dut.io.ldout.bits.uop.exceptionVec(ExceptionNO.loadPageFault))
  accessFaultSeen := accessFaultSeen || (dut.io.ldout.valid && dut.io.ldout.bits.uop.exceptionVec(ExceptionNO.loadAccessFault))
  lsqPageFaultSeen := lsqPageFaultSeen || (dut.io.lsq.ldin.fire && dut.io.lsq.ldin.bits.uop.exceptionVec(ExceptionNO.loadPageFault))
  lsqAccessFaultSeen := lsqAccessFaultSeen || (dut.io.lsq.ldin.fire && dut.io.lsq.ldin.bits.uop.exceptionVec(ExceptionNO.loadAccessFault))
  killSeen := killSeen || (observeKill && dut.io.dcache.s2_kill)

  io.requestSeen := requestSeen
  io.pageFaultSeen := pageFaultSeen
  io.accessFaultSeen := accessFaultSeen
  io.lsqPageFaultSeen := lsqPageFaultSeen
  io.lsqAccessFaultSeen := lsqAccessFaultSeen
  io.killSeen := killSeen
}

class LoadUnitPageFaultUncacheTest extends XSTester with Matchers {
  behavior of "LoadUnit page fault uncache handling"

  private val testConfig = config.alter((site, here, up) => {
    case LogUtilsOptionsKey => LogUtilsOptions(
      here(DebugOptionsKey).EnableDebug,
      here(DebugOptionsKey).EnablePerfDebug,
      here(DebugOptionsKey).FPGAPlatform
    )
    case PerfCounterOptionsKey => PerfCounterOptions(
      here(DebugOptionsKey).EnablePerfDebug && !here(DebugOptionsKey).FPGAPlatform,
      here(DebugOptionsKey).EnableRollingDB && !here(DebugOptionsKey).FPGAPlatform,
      XSPerfLevel.withName(here(DebugOptionsKey).PerfLevel),
      0
    )
  })

  it should "avoid generating an uncache kill for a scalar load when translation already raised a page fault" in {
    test(new LoadUnitPageFaultWrapper(false)(testConfig)).withAnnotations(testAnnos) { dut =>
      dut.clock.step(8)
      dut.io.requestSeen.peek().litToBoolean shouldBe true
      dut.io.pageFaultSeen.peek().litToBoolean shouldBe true
      dut.io.killSeen.peek().litToBoolean shouldBe false
    }
  }

  it should "avoid adding a load access fault on the misalign-buffer path when translation already raised a page fault" in {
    test(new LoadUnitPageFaultWrapper(true)(testConfig)).withAnnotations(testAnnos) { dut =>
      dut.clock.step(8)
      dut.io.requestSeen.peek().litToBoolean shouldBe true
      dut.io.lsqPageFaultSeen.peek().litToBoolean shouldBe true
      dut.io.lsqAccessFaultSeen.peek().litToBoolean shouldBe false
      dut.io.killSeen.peek().litToBoolean shouldBe false
    }
  }
}
SCALAEOF

rm -rf out/xiangshan

echo "HWE_BENCH_RESULTS_START"

status=0
timeout 1200 mill -i xiangshan.test.testOnly xiangshan.LoadUnitPageFaultUncacheTest
status=$?

if [ "$status" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi

echo "HWE_BENCH_RESULTS_END"

exit "$status"
