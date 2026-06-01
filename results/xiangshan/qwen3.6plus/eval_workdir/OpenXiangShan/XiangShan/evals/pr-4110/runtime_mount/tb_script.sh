#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:$PATH"

mkdir -p src/test/scala/cache

cat > src/test/scala/cache/DCacheCmoSourceCapacityTest.scala <<'SCALA'
package cache

import chisel3._
import chiseltest._
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import top.{DefaultConfig, WithCHI}
import xiangshan.{XSCoreParamsKey, XSTileKey}
import xiangshan.cache.{DCache, HasDCacheParameters}

class DCacheCmoCapacityProbe(implicit val p: org.chipsalliance.cde.config.Parameters)
    extends Module
    with HasDCacheParameters {
  val io = IO(new Bundle {
    val hasCMO = Output(Bool())
    val nMissEntries = Output(UInt(16.W))
    val nReleaseEntries = Output(UInt(16.W))
    val nEntries = Output(UInt(16.W))
  })

  io.hasCMO := HasCMO.B
  io.nMissEntries := cfg.nMissEntries.U
  io.nReleaseEntries := cfg.nReleaseEntries.U
  io.nEntries := nEntries.U
}

class DCacheCmoSourceCapacityTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "DCache CMO source capacity"

  it should "include the CMO source slot in the DCache entry budget and TileLink source range" in {
    val baseConfig = new WithCHI ++ new DefaultConfig(1)
    implicit val config: org.chipsalliance.cde.config.Parameters = baseConfig.alterPartial {
      case XSCoreParamsKey => baseConfig(XSTileKey).head.copy()
    }

    val dcache = freechips.rocketchip.diplomacy.LazyModule(new DCache)
    val clientSourceEnd = dcache.clientParameters.endSourceId

    var hasCMO = false
    var nMissEntries = 0
    var nReleaseEntries = 0
    var nEntries = 0

    test(new DCacheCmoCapacityProbe) { dut =>
      hasCMO = dut.io.hasCMO.peek().litToBoolean
      nMissEntries = dut.io.nMissEntries.peek().litValue.toInt
      nReleaseEntries = dut.io.nReleaseEntries.peek().litValue.toInt
      nEntries = dut.io.nEntries.peek().litValue.toInt
    }

    val requiredEntries = nMissEntries + nReleaseEntries + 1
    val requiredClientSourceEnd = requiredEntries + 1

    withClue(
      s"hasCMO=$hasCMO nMissEntries=$nMissEntries nReleaseEntries=$nReleaseEntries " +
      s"nEntries=$nEntries clientSourceEnd=$clientSourceEnd " +
      s"requiredEntries=$requiredEntries requiredClientSourceEnd=$requiredClientSourceEnd"
    ) {
      hasCMO shouldBe true
      nEntries should be >= requiredEntries
      clientSourceEnd should be >= requiredClientSourceEnd
    }
  }
}
SCALA

status=0

echo "HWE_BENCH_RESULTS_START"
if timeout 1200 mill -i xiangshan.test.testOnly cache.DCacheCmoSourceCapacityTest; then
  echo "TEST: dcache_cmo_source_capacity ... PASS"
else
  status=$?
  echo "TEST: dcache_cmo_source_capacity ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
