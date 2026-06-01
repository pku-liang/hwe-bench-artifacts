#!/bin/bash
set -euo pipefail

cd /home/xiangshan
source /etc/xiangshan_tools_path.sh 2>/dev/null || true
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="/usr/local/bin:$JAVA_HOME/bin:$PATH"
export MILL_VERSION="${MILL_VERSION:-0.9.8}"

mkdir -p src/test/scala/xiangshan
cat > src/test/scala/xiangshan/Wb2CtrlLoadDelaySpec.scala <<'EOF'
package xiangshan

import chisel3._
import chiseltest._
import chipsalliance.rocketchip.config.Parameters
import freechips.rocketchip.diplomacy.{LazyModule, LazyModuleImp}
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.must.Matchers
import top.BaseConfig
import xiangshan.backend.exu.Wb2Ctrl

class Wb2CtrlLoadDelayWrapper(implicit p: Parameters) extends LazyModule {
  val inner = LazyModule(new Wb2Ctrl(Seq(LdExeUnitCfg)))

  lazy val module = new LazyModuleImp(this) {
    val io = IO(new Bundle {
      val inValid = Input(Bool())
      val outValid = Output(Bool())
    })

    inner.module.io.redirect.valid := false.B
    inner.module.io.redirect.bits := 0.U.asTypeOf(new Redirect)
    inner.module.io.in(0).valid := io.inValid
    inner.module.io.in(0).ready := true.B
    inner.module.io.in(0).bits := 0.U.asTypeOf(new ExuOutput)
    inner.module.io.elements.get("delayedLoadError").foreach { data =>
      data.asInstanceOf[Vec[Bool]].foreach(_ := false.B)
    }

    io.outValid := inner.module.io.out(0).valid
  }
}

class Wb2CtrlLoadDelaySpec extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "Wb2Ctrl load writeback timing"

  it should "delay load writeback by one cycle" in {
    implicit val p: Parameters = new BaseConfig(1).alterPartial {
      case XSCoreParamsKey => XSCoreParameters(HartId = 0)
    }
    test(LazyModule(new Wb2CtrlLoadDelayWrapper).module) { dut =>
      dut.io.inValid.poke(false.B)
      dut.clock.step()
      dut.io.outValid.expect(false.B)

      dut.io.inValid.poke(true.B)
      dut.io.outValid.expect(false.B)
      dut.clock.step()

      dut.io.outValid.expect(true.B)
      dut.io.inValid.poke(false.B)
      dut.clock.step()
      dut.io.outValid.expect(false.B)
    }
  }
}
EOF

test_name="wb2ctrl_load_writeback_delay"
log_file="/home/xiangshan/wb2ctrl_load_delay.log"
status=0

if timeout 1200s env MILL_VERSION="$MILL_VERSION" /usr/local/bin/mill --no-server \
  XiangShan.test.testOnly xiangshan.Wb2CtrlLoadDelaySpec >"$log_file" 2>&1; then
  result="PASS"
else
  status=$?
  result="FAIL"
  tail -n 200 "$log_file" >&2 || true
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: ${test_name} ... ${result}"
echo "HWE_BENCH_RESULTS_END"

exit "$status"
