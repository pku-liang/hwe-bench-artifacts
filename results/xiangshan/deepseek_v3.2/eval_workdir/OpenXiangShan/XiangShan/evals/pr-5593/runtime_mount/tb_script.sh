#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
if [ -f .mill-version ]; then
  export MILL_VERSION="$(cat .mill-version)"
fi

TEST_NAME="uncache_reject_nonmergeable_same_word_store"
TEST_FILE="src/test/scala/cache/UncacheRejectTest.scala"

mkdir -p "$(dirname "$TEST_FILE")"

cat > "$TEST_FILE" <<'EOF'
package cache

import chisel3._
import chiseltest._
import freechips.rocketchip.diplomacy.{AddressSet, LazyModule, LazyModuleImp, RegionType, TransferSizes}
import freechips.rocketchip.tilelink._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import top.DefaultConfig
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.cache.{MemoryOpConstants, Uncache}
import xiangshan.{DebugOptionsKey, XSCoreParamsKey, XSTileKey}

class StallingTLManager(implicit p: Parameters) extends LazyModule {
  val node = TLManagerNode(Seq(TLSlavePortParameters.v1(
    managers = Seq(TLSlaveParameters.v1(
      address = Seq(AddressSet(0x0, 0xfff)),
      regionType = RegionType.UNCACHED,
      supportsGet = TransferSizes(1, 8),
      supportsPutPartial = TransferSizes(1, 8),
      supportsPutFull = TransferSizes(1, 8),
      fifoId = Some(0)
    )),
    beatBytes = 8
  )))

  class StallingTLManagerImp(wrapper: StallingTLManager) extends LazyModuleImp(wrapper) {
    val (in, _) = node.in.head
    in.a.ready := false.B
    in.b.valid := false.B
    in.c.ready := true.B
    in.d.valid := false.B
    in.d.bits := 0.U.asTypeOf(in.d.bits)
    in.e.ready := true.B
  }

  lazy val module = new StallingTLManagerImp(this)
}

class UncacheConflictHarness(implicit p: Parameters) extends LazyModule {
  val uncache = LazyModule(new Uncache())
  val manager = LazyModule(new StallingTLManager())

  manager.node := uncache.clientNode

  class UncacheConflictHarnessImp(wrapper: UncacheConflictHarness) extends LazyModuleImp(wrapper) {
    val io = IO(new Bundle {
      val reqValid = Input(Bool())
      val reqMask = Input(UInt(8.W))
      val reqReady = Output(Bool())
      val accepted = Output(Bool())
    })

    uncache.module.io.hartId := 0.U
    uncache.module.io.enableOutstanding := true.B
    uncache.module.io.flush.valid := false.B

    uncache.module.io.lsq.req.valid := io.reqValid
    uncache.module.io.lsq.req.bits.robIdx := 0.U.asTypeOf(uncache.module.io.lsq.req.bits.robIdx)
    uncache.module.io.lsq.req.bits.cmd := MemoryOpConstants.M_XWR
    uncache.module.io.lsq.req.bits.addr := "h100".U
    uncache.module.io.lsq.req.bits.vaddr := "h100".U
    uncache.module.io.lsq.req.bits.data := 0.U
    uncache.module.io.lsq.req.bits.mask := io.reqMask
    uncache.module.io.lsq.req.bits.id := 0.U
    uncache.module.io.lsq.req.bits.instrtype := 0.U
    uncache.module.io.lsq.req.bits.nc := true.B
    uncache.module.io.lsq.req.bits.memBackTypeMM := false.B
    uncache.module.io.lsq.req.bits.isFirstIssue := true.B
    uncache.module.io.lsq.req.bits.replayCarry.real_way_en := 0.U
    uncache.module.io.lsq.req.bits.replayCarry.valid := false.B

    uncache.module.io.lsq.resp.ready := false.B

    uncache.module.io.forward.foreach { forward =>
      forward.vaddr := 0.U
      forward.paddr := 0.U
      forward.mask := 0.U
      forward.uop := 0.U.asTypeOf(forward.uop)
      forward.pc := 0.U
      forward.valid := false.B
      forward.sqIdx := 0.U.asTypeOf(forward.sqIdx)
    }

    uncache.module.io.wfi.wfiReq := false.B

    io.reqReady := uncache.module.io.lsq.req.ready
    io.accepted := uncache.module.io.lsq.idResp.valid
  }

  lazy val module = new UncacheConflictHarnessImp(this)
}

class UncacheRejectTest extends AnyFlatSpec with ChiselScalatestTester {
  behavior of "Uncache"

  it should "reject a same-word store that cannot merge" in {
    val defaultConfig = new DefaultConfig(1)
    implicit val config: Parameters = defaultConfig
      .alterPartial({
        case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy()
      })
      .alter((site, here, up) => {
        case LogUtilsOptionsKey => LogUtilsOptions(
          here(DebugOptionsKey).EnableDebug,
          here(DebugOptionsKey).EnablePerfDebug,
          here(DebugOptionsKey).FPGAPlatform,
          here(DebugOptionsKey).EnableXMR
        )
        case PerfCounterOptionsKey => PerfCounterOptions(
          enablePerfPrint = here(DebugOptionsKey).EnablePerfDebug && !here(DebugOptionsKey).FPGAPlatform,
          enablePerfDB = here(DebugOptionsKey).EnableRollingDB && !here(DebugOptionsKey).FPGAPlatform,
          perfLevel = XSPerfLevel.withName(here(DebugOptionsKey).PerfLevel),
          perfDBHartID = 0
        )
      })

    test(LazyModule(new UncacheConflictHarness()).module) { c =>
      c.io.reqValid.poke(false.B)
      c.io.reqMask.poke(0.U)
      c.clock.step()

      c.io.reqValid.poke(true.B)
      c.io.reqMask.poke("b00000001".U)
      c.io.reqReady.expect(true.B)
      c.clock.step()

      c.io.accepted.expect(true.B)

      c.io.reqValid.poke(true.B)
      c.io.reqMask.poke("b00000100".U)
      c.io.reqReady.expect(false.B)
      c.clock.step()

      c.io.accepted.expect(false.B)
    }
  }
}
EOF

rm -rf out/xiangshan/test/testOnly.dest

set +e
timeout 1200 mill -i xiangshan.test.testOnly cache.UncacheRejectTest
status=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
