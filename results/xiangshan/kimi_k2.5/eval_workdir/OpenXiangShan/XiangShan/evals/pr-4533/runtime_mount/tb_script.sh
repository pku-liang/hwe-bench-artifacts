#!/bin/bash
set -euo pipefail

cd /home/xiangshan

mkdir -p src/test/scala/xiangshan/backend/fu/NewCSR

cat > src/test/scala/xiangshan/backend/fu/NewCSR/InterruptFilterVstopiSpec.scala <<'EOF'
package xiangshan.backend.fu.NewCSR

import chisel3._
import chiseltest._
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers

class InterruptFilterReproDut extends Module {
  val io = IO(new Bundle {
    val seip = Input(Bool())
    val seie = Input(Bool())
    val ssip = Input(Bool())
    val ssie = Input(Bool())
    val iid = Output(UInt(12.W))
    val iprio = Output(UInt(8.W))
  })

  val dut = Module(new InterruptFilter)
  dut.io.in := DontCare

  dut.io.in.platform.meip := false.B
  dut.io.in.platform.seip := false.B
  dut.io.in.fromAIA.meip := false.B
  dut.io.in.fromAIA.seip := false.B

  dut.io.in.vsip := 0.U.asTypeOf(dut.io.in.vsip)
  dut.io.in.vsie := 0.U.asTypeOf(dut.io.in.vsie)
  dut.io.in.hvictl := 0.U.asTypeOf(dut.io.in.hvictl)
  dut.io.in.vstopei := 0.U.asTypeOf(dut.io.in.vstopei)
  dut.io.in.hviprio1 := 0.U.asTypeOf(dut.io.in.hviprio1)
  dut.io.in.hviprio2 := 0.U.asTypeOf(dut.io.in.hviprio2)
  dut.io.in.hstatus := DontCare
  dut.io.in.hstatus.VGEIN := 0.U

  dut.io.in.vsip.SEIP := io.seip
  dut.io.in.vsie.SEIE := io.seie
  dut.io.in.vsip.SSIP := io.ssip
  dut.io.in.vsie.SSIE := io.ssie

  io.iid := dut.io.out.vstopi.IID.asUInt
  io.iprio := dut.io.out.vstopi.IPRIO.asUInt
}

class InterruptFilterVstopiSpec extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "InterruptFilter"

  it should "exclude SEI from candidate4 arbitration" in {
    test(new InterruptFilterReproDut) { dut =>
      dut.io.seip.poke(false.B)
      dut.io.seie.poke(false.B)
      dut.io.ssip.poke(false.B)
      dut.io.ssie.poke(false.B)
      dut.reset.poke(true.B)
      dut.clock.step(2)
      dut.reset.poke(false.B)
      dut.clock.step(1)

      dut.io.seip.poke(true.B)
      dut.io.seie.poke(true.B)
      dut.io.ssip.poke(true.B)
      dut.io.ssie.poke(true.B)
      dut.clock.step(2)

      dut.io.iid.expect(InterruptNO.SSI.U)
      dut.io.iprio.expect(0.U)
    }
  }
}
EOF

echo "HWE_BENCH_RESULTS_START"
set +e
timeout 1200 mill -i xiangshan.test.testOnly xiangshan.backend.fu.NewCSR.InterruptFilterVstopiSpec
status=$?
set -e

if [ "$status" -eq 0 ]; then
  echo "TEST: interrupt_filter_vstopi ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: interrupt_filter_vstopi ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit "$status"
