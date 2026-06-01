#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

TEST_NAME="interrupt_filter_priority_regression"
TEST_LOG="/home/xiangshan/${TEST_NAME}.log"

if [ -f /etc/xiangshan_tools_path.sh ]; then
  # Reuse the harness-selected toolchain instead of hardcoding Java or Verilator.
  # The baseline for this PR selects Java 11.
  source /etc/xiangshan_tools_path.sh
fi

mkdir -p src/main/scala/difftest
cat > src/main/scala/difftest/package.scala <<'EOF'
package object difftest {
  import chisel3._

  implicit final class DiffNonRegInterruptPendingEventCompat(private val x: DiffNonRegInterruptPendingEvent) {
    def fromAIAMeip: Bool = WireInit(false.B)
    def fromAIASeip: Bool = WireInit(false.B)
  }
}
EOF

mkdir -p src/test/scala/xiangshan
cat > src/test/scala/xiangshan/InterruptFilterPriorityRegressionTest.scala <<'EOF'
package xiangshan

import chisel3._
import chiseltest._
import firrtl2.options.TargetDirAnnotation
import xiangshan.backend.fu.NewCSR._

class InterruptFilterPriorityCheck extends Module {
  val io = IO(new Bundle {
    val caseIid = Output(UInt(12.W))
  })

  private def getField(target: AnyRef, name: String): Option[AnyRef] = {
    target.getClass.getMethods
      .find(m => m.getParameterCount == 0 && m.getName == name)
      .map(_.invoke(target).asInstanceOf[AnyRef])
  }

  private def lookupPath(root: AnyRef, path: Seq[String]): Option[AnyRef] = {
    path.foldLeft(Option(root)) { case (current, name) => current.flatMap(getField(_, name)) }
  }

  private def connectOptionalPath(root: AnyRef, path: Seq[String], value: BigInt): Unit = {
    lookupPath(root, path).foreach {
      case data: Data => data := value.U(data.getWidth.W).asTypeOf(data)
      case other => throw new IllegalArgumentException(s"Path ${path.mkString(".")} is not Data: ${other.getClass.getName}")
    }
  }

  private val filter = Module(new InterruptFilter)
  filter.io.in := DontCare
  filter.io.in.mip.MEIP := true.B
  filter.io.in.mip.MSIP := true.B
  filter.io.in.mie.MEIE := true.B
  filter.io.in.mie.MSIE := true.B
  filter.io.in.mideleg.MEI := false.B
  filter.io.in.mideleg.MSI := false.B
  filter.io.in.vsip.SEIP := false.B
  filter.io.in.vsie.SEIE := false.B
  filter.io.in.hvictl.VTI := false.B
  filter.io.in.hvictl.DPR := false.B
  filter.io.in.debugIntr := false.B
  filter.io.in.debugMode := false.B
  filter.io.in.nmi := false.B
  filter.io.in.mnstatusNMIE := false.B
  filter.io.in.hvictl.IID := 0.U.asTypeOf(filter.io.in.hvictl.IID)
  filter.io.in.hvictl.IPRIO := 0.U.asTypeOf(filter.io.in.hvictl.IPRIO)
  filter.io.in.hstatus.VGEIN := 0.U.asTypeOf(filter.io.in.hstatus.VGEIN)
  filter.io.in.miprios := ((BigInt(10) << (InterruptNO.MEI * 8)) | (BigInt(1) << (InterruptNO.MSI * 8))).U((64 * 8).W)
  connectOptionalPath(filter.io.in, Seq("platform", "meip"), 1)

  io.caseIid := filter.io.out.mtopi.IID.asUInt
}

class InterruptFilterPriorityRegressionTest extends XSTester {
  behavior of "InterruptFilter"
  it should "treat platform external interrupt as zero-priority MEI" in {
    test(new InterruptFilterPriorityCheck).withAnnotations(Seq(
      TargetDirAnnotation("build/interrupt-filter-priority-regression")
    )) { dut =>
      dut.clock.step(4)
      dut.io.caseIid.expect(InterruptNO.MEI.U)
    }
  }
}
EOF

status=1
attempt=1
while [ "$attempt" -le 3 ]; do
  mill -i xiangshan.test.testOnly xiangshan.InterruptFilterPriorityRegressionTest >"$TEST_LOG" 2>&1
  status=$?
  if [ "$status" -eq 0 ]; then
    break
  fi

  if grep -Eq "Resolution failed for|download error:|SSLProtocolException" "$TEST_LOG" && [ "$attempt" -lt 3 ]; then
    attempt=$((attempt + 1))
    sleep 5
    continue
  fi

  break
done

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ "$status" -ne 0 ]; then
  tail -n 200 "$TEST_LOG"
fi

exit "$status"
