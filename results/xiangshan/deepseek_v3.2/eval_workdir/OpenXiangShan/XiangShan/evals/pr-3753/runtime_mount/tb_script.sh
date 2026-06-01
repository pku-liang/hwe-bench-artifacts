#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export JAVA_HOME="/usr/lib/jvm/java-11-openjdk-amd64"
export PATH="${JAVA_HOME}/bin:${PATH}"
export MILL_VERSION="$(cat .mill-version)"

TEST_NAME="interrupt_filter_aia_topi_priority_matrix"
TEST_LOG="/home/xiangshan/${TEST_NAME}.log"
TEST_DIR="src/test/scala/xiangshan/backend/fu/NewCSR"
TEST_FILE="${TEST_DIR}/InterruptFilterAiaTopiPriorityMatrixSpec.scala"
LEGACY_COMPAT_FILE="src/main/scala/difftest/DiffAIAXtopeiEventCompat.scala"

rm -rf out
mkdir -p "${TEST_DIR}"
rm -f "${LEGACY_COMPAT_FILE}"

git submodule update --init --recursive ready-to-run >/dev/null 2>&1 || true

if ! rg -q "class AIAXtopeiEvent" difftest/src/main/scala/Bundles.scala; then
  cat >> difftest/src/main/scala/Bundles.scala <<'EOF'

class AIAXtopeiEvent extends DifftestBaseBundle with HasValid {
  val mtopei = UInt(64.W)
  val stopei = UInt(64.W)
  val vstopei = UInt(64.W)
}
EOF
fi

if ! rg -q "class DiffAIAXtopeiEvent" difftest/src/main/scala/Difftest.scala; then
  cat >> difftest/src/main/scala/Difftest.scala <<'EOF'

class DiffAIAXtopeiEvent extends AIAXtopeiEvent with DifftestBundle {
  override val desiredCppName: String = "aia_xtopei"
}
EOF
fi

cat > "${TEST_FILE}" <<'EOF'
package xiangshan.backend.fu.NewCSR

import chisel3._
import chiseltest._
import org.scalatest.flatspec.AnyFlatSpec
import xiangshan.backend.fu.NewCSR.CSRDefines.{PrivMode, VirtMode}

class InterruptFilterAiaTopiPriorityMatrixHarness extends Module {
  val io = IO(new Bundle {
    val hsMode = Input(Bool())
    val pending = Input(UInt(64.W))
    val priorities = Input(UInt((64 * 8).W))
    val iid = Output(UInt(12.W))
    val iprio = Output(UInt(8.W))
  })

  private def initData(data: Data): Unit = data match {
    case b: Bool => b := false.B
    case e: CSREnumType => e := e.factory.all.head.asTypeOf(chiselTypeOf(e))
    case u: UInt => u := 0.U
    case s: SInt => s := 0.S
    case v: Vec[Data @unchecked] => v.foreach(initData)
    case r: Record => r.elements.values.foreach(initData)
  }

  val dut = Module(new InterruptFilter)
  val in = Wire(chiselTypeOf(dut.io.in))

  initData(in)
  in.privState.PRVM := PrivMode.M
  when (io.hsMode) {
    in.privState.PRVM := PrivMode.S
  }
  in.privState.V := VirtMode.Off
  in.mnstatusNMIE := true.B
  in.mstatusMIE := true.B
  in.sstatusSIE := true.B

  in.mip.MSIP := io.pending(InterruptNO.MSI)
  in.mip.MTIP := io.pending(InterruptNO.MTI)
  in.mip.MEIP := io.pending(InterruptNO.MEI)
  in.mie.MSIE := io.pending(InterruptNO.MSI)
  in.mie.MTIE := io.pending(InterruptNO.MTI)
  in.mie.MEIE := io.pending(InterruptNO.MEI)
  in.sip.SSIP := io.pending(InterruptNO.SSI)
  in.sip.STIP := io.pending(InterruptNO.STI)
  in.sip.SEIP := io.pending(InterruptNO.SEI)
  in.sie.SSIE := io.pending(InterruptNO.SSI)
  in.sie.STIE := io.pending(InterruptNO.STI)
  in.sie.SEIE := io.pending(InterruptNO.SEI)
  in.miprios := io.priorities
  in.hsiprios := io.priorities

  dut.io.in := in

  io.iid := Mux(io.hsMode, dut.io.out.stopi.IID.asUInt, dut.io.out.mtopi.IID.asUInt)
  io.iprio := Mux(io.hsMode, dut.io.out.stopi.IPRIO.asUInt, dut.io.out.mtopi.IPRIO.asUInt)
}

class InterruptFilterAiaTopiPriorityMatrixSpec extends AnyFlatSpec with ChiselScalatestTester {
  behavior of "InterruptFilter AIA topi priority arbitration"

  private case class TopiCase(
    name: String,
    hsMode: Boolean,
    pending: Seq[Int],
    priorities: Map[Int, Int],
    expectedIid: Int,
    expectedIprio: Int
  )

  private def bit(irq: Int): BigInt = BigInt(1) << irq

  private def pendingBits(irqs: Seq[Int]): BigInt = irqs.foldLeft(BigInt(0))(_ | bit(_))

  private def priorityBits(priorities: Map[Int, Int]): BigInt =
    priorities.foldLeft(BigInt(0)) { case (acc, (irq, priority)) =>
      acc | (BigInt(priority) << (irq * 8))
    }

  private val cases = Seq(
    TopiCase(
      "programmed MEI beats zero MSI",
      hsMode = false,
      pending = Seq(InterruptNO.MSI, InterruptNO.MEI),
      priorities = Map(InterruptNO.MEI -> 1),
      expectedIid = InterruptNO.MEI,
      expectedIprio = 1
    ),
    TopiCase(
      "default MEI beats programmed MSI across the MEI reference",
      hsMode = false,
      pending = Seq(InterruptNO.MEI, InterruptNO.MSI),
      priorities = Map(InterruptNO.MSI -> 2),
      expectedIid = InterruptNO.MEI,
      expectedIprio = 0
    ),
    TopiCase(
      "default MEI beats programmed MTI across the MEI reference",
      hsMode = false,
      pending = Seq(InterruptNO.MEI, InterruptNO.MTI),
      priorities = Map(InterruptNO.MTI -> 5),
      expectedIid = InterruptNO.MEI,
      expectedIprio = 0
    ),
    TopiCase(
      "zero MSI loses to programmed MTI below the MEI reference",
      hsMode = false,
      pending = Seq(InterruptNO.MSI, InterruptNO.MTI),
      priorities = Map(InterruptNO.MTI -> 4),
      expectedIid = InterruptNO.MTI,
      expectedIprio = 4
    ),
    TopiCase(
      "equal non-zero machine priorities use default order",
      hsMode = false,
      pending = Seq(InterruptNO.MSI, InterruptNO.MTI),
      priorities = Map(InterruptNO.MSI -> 7, InterruptNO.MTI -> 7),
      expectedIid = InterruptNO.MSI,
      expectedIprio = 7
    ),
    TopiCase(
      "lower numeric machine priority wins",
      hsMode = false,
      pending = Seq(InterruptNO.MSI, InterruptNO.MTI),
      priorities = Map(InterruptNO.MSI -> 8, InterruptNO.MTI -> 3),
      expectedIid = InterruptNO.MTI,
      expectedIprio = 3
    ),
    TopiCase(
      "all-zero machine priorities use default order",
      hsMode = false,
      pending = Seq(InterruptNO.MEI, InterruptNO.MSI, InterruptNO.MTI),
      priorities = Map.empty,
      expectedIid = InterruptNO.MEI,
      expectedIprio = 1
    ),
    TopiCase(
      "default SEI beats programmed SSI across the SEI reference",
      hsMode = true,
      pending = Seq(InterruptNO.SEI, InterruptNO.SSI),
      priorities = Map(InterruptNO.SSI -> 6),
      expectedIid = InterruptNO.SEI,
      expectedIprio = 0
    ),
    TopiCase(
      "default SEI beats programmed STI across the SEI reference",
      hsMode = true,
      pending = Seq(InterruptNO.SEI, InterruptNO.STI),
      priorities = Map(InterruptNO.STI -> 6),
      expectedIid = InterruptNO.SEI,
      expectedIprio = 0
    ),
    TopiCase(
      "zero SSI loses to programmed STI below the SEI reference",
      hsMode = true,
      pending = Seq(InterruptNO.SSI, InterruptNO.STI),
      priorities = Map(InterruptNO.STI -> 4),
      expectedIid = InterruptNO.STI,
      expectedIprio = 4
    ),
    TopiCase(
      "equal non-zero HS priorities use default order",
      hsMode = true,
      pending = Seq(InterruptNO.SSI, InterruptNO.STI),
      priorities = Map(InterruptNO.SSI -> 7, InterruptNO.STI -> 7),
      expectedIid = InterruptNO.SSI,
      expectedIprio = 7
    ),
    TopiCase(
      "all-zero HS priorities use default order",
      hsMode = true,
      pending = Seq(InterruptNO.SEI, InterruptNO.SSI, InterruptNO.STI),
      priorities = Map.empty,
      expectedIid = InterruptNO.SEI,
      expectedIprio = 1
    )
  )

  it should "select the expected IID and IPRIO for mixed programmed and default priorities" in {
    test(new InterruptFilterAiaTopiPriorityMatrixHarness) { dut =>
      cases.foreach { c =>
        dut.io.hsMode.poke(c.hsMode.B)
        dut.io.pending.poke(pendingBits(c.pending).U(64.W))
        dut.io.priorities.poke(priorityBits(c.priorities).U((64 * 8).W))
        dut.clock.step(1)
        dut.io.iid.expect(c.expectedIid.U, s"${c.name}: IID")
        dut.io.iprio.expect(c.expectedIprio.U, s"${c.name}: IPRIO")
      }
    }
  }
}
EOF

echo "HWE_BENCH_RESULTS_START"
set +e
timeout 1200s mill -i xiangshan.test.testOnly xiangshan.backend.fu.NewCSR.InterruptFilterAiaTopiPriorityMatrixSpec 2>&1 | tee "${TEST_LOG}"
status=${PIPESTATUS[0]}
set -e

if [ "${status}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ "${status}" -ne 0 ]; then
  tail -n 200 "${TEST_LOG}" || true
fi

exit "${status}"
