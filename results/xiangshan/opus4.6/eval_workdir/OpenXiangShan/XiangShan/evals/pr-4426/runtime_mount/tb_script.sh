#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export HOME=/home/xiangshan
export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export XDG_CACHE_HOME=/home/xiangshan/.cache
export COURSIER_CACHE=/home/xiangshan/.cache/coursier
export MILL_NO_SERVER=1
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:/usr/local/bin:$PATH"

if [[ -z "${MILL_VERSION:-}" && -f .mill-version ]]; then
  export MILL_VERSION
  MILL_VERSION="$(tr -d ' \t\r\n' < .mill-version)"
fi

MILL_CMD=mill
if [[ -n "${MILL_VERSION:-}" && -x /usr/local/bin/install-mill-version ]]; then
  /usr/local/bin/install-mill-version "$MILL_VERSION"
  MILL_CMD="/tools/mill/bin/mill-${MILL_VERSION}"
fi

mkdir -p "$XDG_CACHE_HOME" "$COURSIER_CACHE" src/test/scala/xiangshan

cat > src/test/scala/xiangshan/LoadUnitFirstPassUncacheMisalignTest.scala <<'EOF'
package xiangshan

import chisel3._
import chisel3.util._
import chiseltest._
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import org.chipsalliance.cde.config.Parameters
import top.DefaultConfig
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.backend.regfile.IntPregParams
import xiangshan.cache.mmu.Pbmt
import xiangshan.mem.Bundles._
import xiangshan.mem.LoadUnit

class LoadUnitFirstPassUncacheMisalignHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val misalignBufValid = Output(Bool())
    val lsqLdinValid = Output(Bool())
    val lsqLdinUpdateAddrValid = Output(Bool())
    val lsqLdinNc = Output(Bool())
  })

  val dut = Module(new LoadUnit)

  private def zeros[T <: Data](x: T): T = 0.U.asTypeOf(chiselTypeOf(x))
  private def zeroBytes(x: Vec[UInt]): Vec[UInt] = VecInit(Seq.fill(x.length)(0.U(x.head.getWidth.W)))
  private def zeroBools(x: Vec[Bool]): Vec[Bool] = VecInit(Seq.fill(x.length)(false.B))

  private def tieOffLoadForward(x: LoadForwardQueryIO): Unit = {
    x.forwardMaskFast := zeroBools(x.forwardMaskFast)
    x.forwardMask := zeroBools(x.forwardMask)
    x.forwardData := zeroBytes(x.forwardData)
    x.dataInvalid := false.B
    x.matchInvalid := false.B
    x.addrInvalid := false.B
  }

  private def tieOffPipeLoadForward(x: PipeLoadForwardQueryIO): Unit = {
    tieOffLoadForward(x)
    x.dataInvalidFast := false.B
    x.dataInvalidSqIdx := zeros(x.dataInvalidSqIdx)
    x.addrInvalidSqIdx := zeros(x.addrInvalidSqIdx)
  }

  val baseAddr = "h1009".U(dut.io.ldin.bits.src(0).getWidth.W)
  val fullAddr = "h1009".U(dut.io.tlb.resp.bits.fullva.getWidth.W)

  dut.io.redirect.valid := false.B
  dut.io.redirect.bits := zeros(dut.io.redirect.bits)
  dut.io.csrCtrl := zeros(dut.io.csrCtrl)
  dut.io.csrCtrl.hd_misalign_ld_enable := true.B

  dut.io.ldin.valid := io.start
  dut.io.ldin.bits := zeros(dut.io.ldin.bits)
  dut.io.ldin.bits.src(0) := baseAddr
  dut.io.ldin.bits.uop.fuOpType := LSUOpType.ld
  dut.io.ldin.bits.uop.rfWen := true.B
  dut.io.ldin.bits.uop.pdest := 1.U
  dut.io.ldin.bits.uop.pc := "h80000000".U
  dut.io.ldin.bits.isFirstIssue := true.B
  dut.io.ldout.ready := true.B

  dut.io.vecldin.valid := false.B
  dut.io.vecldin.bits := zeros(dut.io.vecldin.bits)
  dut.io.vecldout.ready := true.B

  dut.io.misalign_ldin.valid := false.B
  dut.io.misalign_ldin.bits := zeros(dut.io.misalign_ldin.bits)

  dut.io.tlb.req.ready := true.B
  dut.io.tlb.resp.valid := true.B
  dut.io.tlb.resp.bits := zeros(dut.io.tlb.resp.bits)
  dut.io.tlb_hint := zeros(dut.io.tlb_hint)
  dut.io.tlb.resp.bits.fullva := fullAddr
  dut.io.tlb.resp.bits.miss := false.B
  dut.io.tlb.resp.bits.fastMiss := false.B
  dut.io.tlb.resp.bits.ptwBack := false.B
  dut.io.tlb.resp.bits.paddr.foreach { x =>
    x := "h1009".U(x.getWidth.W)
  }
  dut.io.tlb.resp.bits.pbmt.foreach(_ := Pbmt.nc)

  dut.io.pmp := zeros(dut.io.pmp)

  dut.io.dcache.req.ready := true.B
  dut.io.dcache.resp.valid := false.B
  dut.io.dcache.resp.bits := zeros(dut.io.dcache.resp.bits)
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

  tieOffLoadForward(dut.io.sbuffer)
  tieOffLoadForward(dut.io.ubuffer)
  tieOffPipeLoadForward(dut.io.lsq.forward)

  dut.io.lsq.uncache.valid := false.B
  dut.io.lsq.uncache.bits := zeros(dut.io.lsq.uncache.bits)
  dut.io.lsq.ldin.ready := true.B
  dut.io.lsq.ld_raw_data := zeros(dut.io.lsq.ld_raw_data)
  dut.io.lsq.nc_ldin.valid := false.B
  dut.io.lsq.nc_ldin.bits := zeros(dut.io.lsq.nc_ldin.bits)
  dut.io.lsq.ldld_nuke_query.req.ready := true.B
  dut.io.lsq.ldld_nuke_query.resp.valid := false.B
  dut.io.lsq.ldld_nuke_query.resp.bits := zeros(dut.io.lsq.ldld_nuke_query.resp.bits)
  dut.io.lsq.stld_nuke_query.req.ready := true.B
  dut.io.lsq.stld_nuke_query.resp.valid := false.B
  dut.io.lsq.stld_nuke_query.resp.bits := zeros(dut.io.lsq.stld_nuke_query.resp.bits)
  dut.io.lsq.lqDeqPtr := zeros(dut.io.lsq.lqDeqPtr)

  dut.io.tl_d_channel := zeros(dut.io.tl_d_channel)
  dut.io.forward_mshr.forward_mshr := false.B
  dut.io.forward_mshr.forwardData := zeroBytes(dut.io.forward_mshr.forwardData)
  dut.io.forward_mshr.forward_result_valid := false.B
  dut.io.forward_mshr.corrupt := false.B
  dut.io.l2_hint.valid := false.B
  dut.io.l2_hint.bits := zeros(dut.io.l2_hint.bits)

  dut.io.fromCsrTrigger := zeros(dut.io.fromCsrTrigger)
  dut.io.prefetch_req.valid := false.B
  dut.io.prefetch_req.bits := zeros(dut.io.prefetch_req.bits)
  dut.io.l2l_fwd_in := zeros(dut.io.l2l_fwd_in)
  dut.io.ld_fast_match := false.B
  dut.io.ld_fast_fuOpType := 0.U
  dut.io.ld_fast_imm := 0.U

  dut.io.stld_nuke_query.foreach { x =>
    x.valid := false.B
    x.bits := zeros(x.bits)
  }

  dut.io.replay.valid := false.B
  dut.io.replay.bits := zeros(dut.io.replay.bits)
  dut.io.lq_rep_full := false.B

  dut.io.fast_rep_in.valid := false.B
  dut.io.fast_rep_in.bits := zeros(dut.io.fast_rep_in.bits)
  dut.io.fast_rep_out.ready := true.B

  dut.io.misalign_buf.ready := true.B
  dut.io.misalign_allow_spec := true.B

  dut.io.correctMissTrain := false.B

  io.misalignBufValid := dut.io.misalign_buf.valid
  io.lsqLdinValid := dut.io.lsq.ldin.valid
  io.lsqLdinUpdateAddrValid := dut.io.lsq.ldin.bits.updateAddrValid
  io.lsqLdinNc := dut.io.lsq.ldin.bits.nc
}

class LoadUnitFirstPassUncacheMisalignTest extends AnyFlatSpec with ChiselScalatestTester with Matchers with HasTestAnnos {
  val defaultConfig = new DefaultConfig
  implicit val config: Parameters = defaultConfig
    .alterPartial {
      case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy(
        intPreg = IntPregParams(
          numEntries = 64,
          numRead = Some(14),
          numWrite = Some(8),
        ),
      )
    }
    .alter((site, here, up) => {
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

  behavior of "LoadUnit first-pass uncache misalign routing"

  it should "keep a misaligned NC load on the uncache path instead of entering the misalign buffer" in {
    test(new LoadUnitFirstPassUncacheMisalignHarness).withAnnotations(testAnnos) { dut =>
      dut.io.start.poke(false.B)
      dut.clock.step()

      dut.io.start.poke(true.B)
      dut.clock.step()
      dut.io.start.poke(false.B)

      var sawLoadQueueEntry = false
      var sawUpdateAddrValid = false
      var sawNc = false
      var sawMisalignBuf = false

      for (_ <- 0 until 8) {
        if (dut.io.misalignBufValid.peek().litToBoolean) {
          sawMisalignBuf = true
        }
        if (dut.io.lsqLdinValid.peek().litToBoolean) {
          sawLoadQueueEntry = true
          if (dut.io.lsqLdinUpdateAddrValid.peek().litToBoolean) {
            sawUpdateAddrValid = true
          }
          if (dut.io.lsqLdinNc.peek().litToBoolean) {
            sawNc = true
          }
        }
        dut.clock.step()
      }

      println(s"summary: sawLoadQueueEntry=$sawLoadQueueEntry sawNc=$sawNc sawUpdateAddrValid=$sawUpdateAddrValid sawMisalignBuf=$sawMisalignBuf")
      assert(sawLoadQueueEntry, "LoadUnit never produced a load-queue entry for the misaligned NC load")
      assert(sawNc, "The load-queue entry was not marked as NC")
      assert(sawUpdateAddrValid, "The misaligned NC load never exposed updateAddrValid to the load queue")
      assert(!sawMisalignBuf, "The misaligned NC load entered the misalign buffer")
    }
  }
}
EOF

status=0

echo "HWE_BENCH_RESULTS_START"
if timeout 1200 "$MILL_CMD" -i xiangshan.test.testOnly xiangshan.LoadUnitFirstPassUncacheMisalignTest; then
  echo "TEST: loadunit_first_pass_uncache_misalign ... PASS"
else
  status=$?
  echo "TEST: loadunit_first_pass_uncache_misalign ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
