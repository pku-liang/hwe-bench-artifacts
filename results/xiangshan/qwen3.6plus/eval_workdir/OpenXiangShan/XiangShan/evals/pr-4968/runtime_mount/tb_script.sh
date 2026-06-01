#!/bin/bash
set -u

cd /home/xiangshan

if [[ -f /etc/xiangshan_tools_path.sh ]]; then
  source /etc/xiangshan_tools_path.sh
fi

mkdir -p src/test/scala/xiangshan/frontend/bpu

cat > src/test/scala/xiangshan/frontend/bpu/TageResetCompatibilityTest.scala <<'SCALA'
package xiangshan.frontend.bpu

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import scala.language.reflectiveCalls
import top.MinimalConfig
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import utility.sram.SramHelper
import xiangshan.{DebugOptionsKey, XSCoreParamsKey, XSTileKey}
import xiangshan.frontend.PrunedAddrInit
import xiangshan.frontend.bpu.mbtb.MainBtbResult
import xiangshan.frontend.bpu.tage.Tage

object ResetDoneCompat {
  type HasResetDone = { val resetDone: Bool }

  def get(io: Any): Bool = {
    try {
      io.asInstanceOf[HasResetDone].resetDone
    } catch {
      case _: Throwable => true.B
    }
  }
}

class TageResetCompatibilityHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val metaValid = Output(Bool())
  })

  val tage = Module(new Tage)
  val sramBroadcast = SramHelper.genBroadCastBundleTop()
  sramBroadcast := 0.U.asTypeOf(sramBroadcast.cloneType)

  val gate = ResetDoneCompat.get(tage.io)

  val s1_fire = RegNext(gate, init = false.B)
  val s2_fire = RegNext(s1_fire, init = false.B)
  val s3_fire = RegNext(s2_fire, init = false.B)

  tage.io.enable := true.B
  tage.io.stageCtrl.s0_fire := gate
  tage.io.stageCtrl.s1_fire := s1_fire
  tage.io.stageCtrl.s2_fire := s2_fire
  tage.io.stageCtrl.s3_fire := s3_fire
  tage.io.startVAddr := PrunedAddrInit("h8000_0000".U)
  tage.io.train.valid := false.B
  tage.io.train.bits := 0.U.asTypeOf(tage.io.train.bits.cloneType)

  tage.io.mbtbResult := 0.U.asTypeOf(new MainBtbResult)
  tage.io.mbtbResult.hitMask(0) := true.B
  tage.io.mbtbResult.positions(0) := 0.U
  tage.io.mbtbResult.targets(0) := PrunedAddrInit("h8000_0040".U)
  tage.io.mbtbResult.attributes(0) := BranchAttribute.Conditional

  io.metaValid := tage.io.meta.valid
}

class TageResetCompatibilityTest extends AnyFlatSpec with ChiselScalatestTester {
  behavior of "Tage reset gating"

  it should "not produce tage meta until sram reset is complete" in {
    val configBase = new MinimalConfig(1)
    implicit val config: Parameters = configBase
      .alterPartial {
        case XSCoreParamsKey => configBase(XSTileKey).head.copy()
      }
      .alter((site, here, up) => {
        case LogUtilsOptionsKey => LogUtilsOptions(
          here(DebugOptionsKey).EnableDebug,
          here(DebugOptionsKey).EnablePerfDebug,
          here(DebugOptionsKey).FPGAPlatform
        )
        case PerfCounterOptionsKey => PerfCounterOptions(
          here(DebugOptionsKey).EnablePerfDebug && !here(DebugOptionsKey).FPGAPlatform,
          false,
          XSPerfLevel.withName(here(DebugOptionsKey).PerfLevel),
          0
        )
      })

    test(new TageResetCompatibilityHarness).withAnnotations(Seq(VerilatorBackendAnnotation)) { dut =>
      var firstMeta = -1
      for (cycle <- 0 until 600) {
        if (firstMeta < 0 && dut.io.metaValid.peek().litToBoolean) {
          firstMeta = cycle
        }
        dut.clock.step()
      }
      println(s"firstMetaCycle=$firstMeta")
      assert(firstMeta >= 20, s"tage meta arrived too early: $firstMeta")
      assert(firstMeta < 600, s"tage meta never arrived: $firstMeta")
    }
  }
}
SCALA

set +e
mkdir -p .hwe-bin
cat > .hwe-bin/make <<'SH'
#!/bin/bash
if [[ -x /tools/verilator/share/verilator/bin/verilator_includer ]]; then
  verilator_root=/tools/verilator/share/verilator
else
  verilator_root=/tools/verilator
fi
exec /usr/bin/make VERILATOR_ROOT="$verilator_root" "$@"
SH
chmod +x .hwe-bin/make
export PATH=/home/xiangshan/.hwe-bin:/tools/verilator/bin:$PATH
mill -i -Djvm-xmx=8G xiangshan.test.testOnly xiangshan.frontend.bpu.TageResetCompatibilityTest
status=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ $status -eq 0 ]]; then
  echo "TEST: tage_reset_compatibility ... PASS"
else
  echo "TEST: tage_reset_compatibility ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit $status
