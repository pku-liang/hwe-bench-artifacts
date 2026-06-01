#!/bin/bash

set -u -o pipefail

cd /home/xiangshan || exit 1

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export NEMU_HOME="${NEMU_HOME:-/home/xiangshan/ready-to-run}"

if [ -z "${MILL_VERSION:-}" ] && [ -f .mill-version ]; then
  export MILL_VERSION
  MILL_VERSION="$(cat .mill-version)"
fi

mkdir -p /home/xiangshan/src/test/scala/cache

cat > /home/xiangshan/src/test/scala/cache/LoadPipeBtoTOccupyTest.scala <<'EOF'
package cache

import chisel3._
import chisel3.util._
import chiseltest._
import freechips.rocketchip.tilelink.ClientStates
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import top.DefaultConfig
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.cache._
import xiangshan.{XSCoreParamsKey, XSTileKey}

class LoadPipeBtoTOccupyHarness(implicit p: Parameters) extends DCacheModule {
  val io = IO(new Bundle {
    val issue = Input(Bool())
    val setIdx = Input(UInt(idxBits.W))
    val uncancelledMissFire = Output(Bool())
    val replay = Output(Bool())
    val mqNack = Output(Bool())
  })

  val dut = Module(new LoadPipe(0))

  def makeAddr(setIdx: UInt): UInt = Cat(0.U((VAddrBits - idxBits - blockOffBits).W), setIdx, 0.U(blockOffBits.W))

  val reqAddr = makeAddr(io.setIdx)
  val s1PAddr = RegEnable(reqAddr, 0.U(PAddrBits.W), io.issue)

  dut.io.lsu.req.valid := io.issue
  dut.io.lsu.req.bits.cmd := MemoryOpConstants.M_PFW
  dut.io.lsu.req.bits.vaddr := reqAddr
  dut.io.lsu.req.bits.vaddr_dup := reqAddr
  dut.io.lsu.req.bits.data := 0.U
  dut.io.lsu.req.bits.mask := 0.U
  dut.io.lsu.req.bits.id := 0.U
  dut.io.lsu.req.bits.instrtype := DCACHE_PREFETCH_SOURCE.U
  dut.io.lsu.req.bits.isFirstIssue := true.B
  dut.io.lsu.req.bits.replayCarry := 0.U.asTypeOf(dut.io.lsu.req.bits.replayCarry)
  dut.io.lsu.req.bits.lqIdx := 0.U.asTypeOf(dut.io.lsu.req.bits.lqIdx)
  dut.io.lsu.req.bits.debug_robIdx := 0.U
  dut.io.lsu.resp.ready := true.B
  dut.io.lsu.s1_kill_data_read := false.B
  dut.io.lsu.s1_kill := false.B
  dut.io.lsu.s2_kill := false.B
  dut.io.lsu.s0_pc := 0.U
  dut.io.lsu.s1_pc := 0.U
  dut.io.lsu.s2_pc := 0.U
  dut.io.lsu.replacementUpdated := false.B
  dut.io.lsu.is128Req := false.B
  dut.io.lsu.pf_source := 0.U
  dut.io.lsu.s1_paddr_dup_lsu := s1PAddr
  dut.io.lsu.s1_paddr_dup_dcache := s1PAddr

  dut.io.dwpu.req(0).ready := true.B
  dut.io.dwpu.resp(0).valid := false.B
  dut.io.dwpu.resp(0).bits := 0.U.asTypeOf(dut.io.dwpu.resp(0).bits)

  dut.io.load128Req := false.B
  dut.io.nack := false.B

  dut.io.meta_read.ready := true.B
  val branchMeta = Wire(new Meta)
  branchMeta := 0.U.asTypeOf(new Meta)
  branchMeta.coh.state := ClientStates.Branch
  dut.io.meta_resp(0) := branchMeta
  for (w <- 1 until nWays) {
    dut.io.meta_resp(w) := 0.U.asTypeOf(new Meta)
  }
  dut.io.extra_meta_resp.foreach(_ := 0.U.asTypeOf(new DCacheExtraMeta))

  dut.io.tag_read.ready := true.B
  dut.io.tag_resp(0) := cacheParams.tagCode.encode(0.U(tagBits.W))
  for (w <- 1 until nWays) {
    dut.io.tag_resp(w) := 0.U
  }
  dut.io.vtag_update.valid := false.B
  dut.io.vtag_update.bits := 0.U.asTypeOf(dut.io.vtag_update.bits)

  dut.io.banked_data_read.ready := true.B
  dut.io.banked_data_resp.foreach(_ := 0.U.asTypeOf(new L1BankedDataReadResult))
  dut.io.read_error_delayed.foreach(_ := false.B)

  dut.io.access_flag_write.ready := true.B
  dut.io.prefetch_flag_write.ready := true.B
  dut.io.bank_conflict_slow := false.B

  dut.io.miss_req.ready := true.B
  dut.io.miss_resp := 0.U.asTypeOf(new MissResp)
  dut.io.wbq_block_miss_req := false.B

  dut.io.replace_way.way := 0.U

  // Model a full same-set BtoT occupancy check.
  dut.io.occupy_fail := dut.io.occupy_set === 0.U

  dut.io.disable_ld_fast_wakeup := false.B
  dut.io.pseudo_error.valid := false.B
  dut.io.pseudo_error.bits := 0.U.asTypeOf(dut.io.pseudo_error.bits)

  dut.io.bloom_filter_query.resp.valid := false.B
  dut.io.bloom_filter_query.resp.bits.res := false.B
  dut.io.counter_filter_query.resp := false.B

  io.uncancelledMissFire := dut.io.miss_req.fire && !dut.io.miss_req.bits.cancel
  io.replay := dut.io.lsu.resp.valid && dut.io.lsu.resp.bits.replay
  io.mqNack := dut.io.lsu.s2_mq_nack
}

class LoadPipeBtoTOccupyTest extends AnyFlatSpec with ChiselScalatestTester {
  behavior of "LoadPipe"

  it should "replay instead of sending an uncancelled miss when BtoT occupancy fails" in {
    val defaultConfig = new DefaultConfig
    implicit val config: Parameters = defaultConfig
      .alterPartial {
        case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy()
      }
      .alter((site, here, up) => {
        case LogUtilsOptionsKey => LogUtilsOptions(
          enableDebug = false,
          enablePerf = false,
          fpgaPlatform = false
        )
        case PerfCounterOptionsKey => PerfCounterOptions(
          enablePerfPrint = false,
          enablePerfDB = false,
          perfLevel = XSPerfLevel.NORMAL,
          perfDBHartID = 0
        )
      })

    test(new LoadPipeBtoTOccupyHarness) { c =>
      c.io.issue.poke(true.B)
      c.io.setIdx.poke(0.U)
      c.clock.step()

      c.io.issue.poke(true.B)
      c.io.setIdx.poke(1.U)
      c.clock.step()

      c.io.issue.poke(false.B)
      c.io.setIdx.poke(1.U)

      c.io.uncancelledMissFire.expect(false.B)
      c.io.replay.expect(true.B)
      c.io.mqNack.expect(true.B)
    }
  }
}
EOF

test_name="loadpipe_btot_occupy"
test_target="cache.LoadPipeBtoTOccupyTest"
run_log="/home/xiangshan/${test_name}.log"
status=0

timeout 1200 mill -i xiangshan.test.testOnly "${test_target}" >"${run_log}" 2>&1
status=$?

cat "${run_log}"

echo "HWE_BENCH_RESULTS_START"
if [ "${status}" -eq 0 ]; then
  echo "TEST: ${test_name} ... PASS"
else
  echo "TEST: ${test_name} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ "${status}" -eq 0 ]; then
  exit 0
fi

exit 1
