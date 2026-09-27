#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"

TEST_NAME="waylookup_stalls_after_access_fault"
TEST_FILE="/home/xiangshan/src/test/scala/xiangshan/frontend/icache/ICacheWayLookupExceptionStallTest.scala"

cleanup() {
  rm -f "$TEST_FILE"
}

trap cleanup EXIT

mkdir -p "$(dirname "$TEST_FILE")"
cat > "$TEST_FILE" <<'EOF'
package xiangshan.frontend.icache

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.must.Matchers
import top.DefaultConfig
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.{DebugOptionsKey, XSCoreParamsKey, XSTileKey}

class ICacheWayLookupExceptionStallTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  private val baseConfig = new DefaultConfig
  implicit val defaultConfig: Parameters = baseConfig.alterPartial {
    case XSCoreParamsKey => baseConfig(XSTileKey).head
    case PerfCounterOptionsKey => PerfCounterOptions(
      enablePerfPrint = false,
      enablePerfDB = false,
      perfLevel = XSPerfLevel.CRITICAL,
      perfDBHartID = 0
    )
  }.alter((site, here, up) => {
    case LogUtilsOptionsKey => LogUtilsOptions(
      here(DebugOptionsKey).EnableDebug,
      here(DebugOptionsKey).EnablePerfDebug,
      here(DebugOptionsKey).FPGAPlatform,
      here(DebugOptionsKey).EnableXMR
    )
  })

  private def pokeFlushDefaults(dut: ICacheWayLookup): Unit = {
    dut.io.flush.poke(false.B)
    dut.io.flushFromBpu.s3.valid.poke(false.B)
    dut.io.flushFromBpu.s3.bits.flag.poke(false.B)
    dut.io.flushFromBpu.s3.bits.value.poke(0.U)
  }

  private def pokeUpdateDefaults(dut: ICacheWayLookup): Unit = {
    dut.io.update.valid.poke(false.B)
    dut.io.update.bits.blkPAddr.poke(0.U)
    dut.io.update.bits.vSetIdx.poke(0.U)
    dut.io.update.bits.waymask.poke(0.U)
    dut.io.update.bits.data.poke(0.U)
    dut.io.update.bits.maybeRvcMap.poke(0.U)
    dut.io.update.bits.corrupt.poke(false.B)
  }

  private def pokeWriteDefaults(dut: ICacheWayLookup): Unit = {
    dut.io.write.bits.vSetIdx.foreach(_.poke(0.U))
    dut.io.write.bits.waymask.foreach(_.poke(0.U))
    dut.io.write.bits.maybeRvcMap.foreach(_.poke(0.U))
    dut.io.write.bits.metaCodes.foreach(_.poke(0.U))
    dut.io.write.bits.pTag.poke(0.U)
    dut.io.write.bits.itlbException.value.poke(0.U)
    dut.io.write.bits.itlbPbmt.poke(0.U)
    dut.io.write.bits.gpAddr.addr.poke(0.U)
    dut.io.write.bits.isForVSnonLeafPTE.poke(false.B)
    dut.io.write.bits.ftqIdx.flag.poke(false.B)
    dut.io.write.bits.ftqIdx.value.poke(0.U)
  }

  behavior of "ICacheWayLookup"
  it should "stall further writes after an access fault until flush" in {
    test(new ICacheWayLookup) { dut =>
      dut.io.read.ready.poke(false.B)
      dut.io.write.valid.poke(false.B)
      pokeFlushDefaults(dut)
      pokeUpdateDefaults(dut)
      pokeWriteDefaults(dut)
      dut.clock.step()

      dut.io.write.valid.poke(true.B)
      dut.io.write.bits.itlbException.value.poke(3.U)
      dut.io.write.ready.expect(true.B)
      dut.clock.step()

      pokeWriteDefaults(dut)
      dut.io.write.valid.poke(true.B)
      dut.io.write.ready.expect(false.B)

      dut.io.flush.poke(true.B)
      dut.clock.step()

      pokeFlushDefaults(dut)
      dut.io.write.ready.expect(true.B)
    }
  }
}
EOF

echo "HWE_BENCH_RESULTS_START"
if mill -i -Djvm-xmx=8G -Djvm-xss=64m xiangshan.test.testOnly xiangshan.frontend.icache.ICacheWayLookupExceptionStallTest; then
  echo "TEST: ${TEST_NAME} ... PASS"
  status=0
else
  echo "TEST: ${TEST_NAME} ... FAIL"
  status=1
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
