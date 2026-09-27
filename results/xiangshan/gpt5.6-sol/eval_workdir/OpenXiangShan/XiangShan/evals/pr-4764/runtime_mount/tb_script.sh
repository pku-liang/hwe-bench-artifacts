#!/bin/bash
set -u -o pipefail

cd /home/xiangshan || exit 1

cat > src/test/scala/xiangshan/TrapEntryHardwareErrorTest.scala <<'EOF'
package xiangshan

import chisel3._
import chisel3.util.Cat
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import xiangshan.backend.fu.NewCSR.CSRDefines.{HgatpMode, PrivMode, SatpMode, VirtMode}
import xiangshan.backend.fu.NewCSR.CSREvents.TrapEntryMEventModule

class TrapEntryHardwareErrorProbe(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val mtval = Output(UInt(64.W))
    val gva = Output(UInt(1.W))
    val interrupt = Output(UInt(1.W))
    val exceptionCode = Output(UInt(63.W))
  })

  val dut = Module(new TrapEntryMEventModule)

  dut.valid := true.B
  dut.in := DontCare

  dut.in.causeNO := Cat(0.U(1.W), ExceptionNO.hardwareError.U(63.W)).asTypeOf(chiselTypeOf(dut.in.causeNO))
  dut.in.trapPc := 0.U
  dut.in.trapPcGPA := 0.U
  dut.in.trapInst.valid := false.B
  dut.in.trapInst.bits := 0.U
  dut.in.fetchMalTval := 0.U
  dut.in.isCrossPageIPF := false.B
  dut.in.isHls := false.B
  dut.in.isFetchMalAddr := false.B
  dut.in.isFetchBkpt := false.B
  dut.in.trapIsForVSnonLeafPTE := false.B
  dut.in.hasDTExcp := false.B
  dut.in.iMode.PRVM := PrivMode.U.asUInt.asTypeOf(chiselTypeOf(dut.in.iMode.PRVM))
  dut.in.iMode.V := VirtMode.Off.asUInt.asTypeOf(chiselTypeOf(dut.in.iMode.V))
  dut.in.dMode.PRVM := PrivMode.S.asUInt.asTypeOf(chiselTypeOf(dut.in.dMode.PRVM))
  dut.in.dMode.V := VirtMode.On.asUInt.asTypeOf(chiselTypeOf(dut.in.dMode.V))
  dut.in.privState.PRVM := PrivMode.S.asUInt.asTypeOf(chiselTypeOf(dut.in.privState.PRVM))
  dut.in.privState.V := VirtMode.On.asUInt.asTypeOf(chiselTypeOf(dut.in.privState.V))
  dut.in.mstatus.MIE := 0.U.asTypeOf(chiselTypeOf(dut.in.mstatus.MIE))
  dut.in.satp.MODE := SatpMode.Bare.asUInt.asTypeOf(chiselTypeOf(dut.in.satp.MODE))
  dut.in.vsatp.MODE := SatpMode.Bare.asUInt.asTypeOf(chiselTypeOf(dut.in.vsatp.MODE))
  dut.in.hgatp.MODE := HgatpMode.Bare.asUInt.asTypeOf(chiselTypeOf(dut.in.hgatp.MODE))
  dut.in.memExceptionVAddr := "h0000123456789abc".U
  dut.in.memExceptionGPAddr := 0.U
  dut.in.memExceptionIsForVSnonLeafPTE := false.B
  dut.in.pcFromXtvec := "h80000000".U

  io.mtval := dut.out.mtval.bits.ALL.asUInt
  io.gva := dut.out.mstatus.bits.GVA.asUInt
  io.interrupt := dut.out.mcause.bits.Interrupt.asUInt
  io.exceptionCode := dut.out.mcause.bits.ExceptionCode.asUInt
}

class TrapEntryHardwareErrorTest extends XSTester {
  behavior of "TrapEntryMEventModule"
  it should "treat hardwareError as a memory exception" in {
    test(new TrapEntryHardwareErrorProbe()(config)) { dut =>
      dut.clock.step()
      dut.io.mtval.expect("h0000123456789abc".U)
      dut.io.gva.expect(1.U)
      dut.io.interrupt.expect(0.U)
      dut.io.exceptionCode.expect(ExceptionNO.hardwareError.U)
    }
  }
}
EOF

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export NEMU_HOME=/home/xiangshan/ready-to-run
export RISCV_HOME=/tools/riscv

log_file=/home/xiangshan/trap_entry_hardware_error.log
status=0

timeout 1200s mill -i -Djvm-xmx=8G -Djvm-xss=256m \
  xiangshan.test.testOnly xiangshan.TrapEntryHardwareErrorTest >"$log_file" 2>&1 || status=$?

cat "$log_file"

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: trap_entry_hardware_error ... PASS"
else
  echo "TEST: trap_entry_hardware_error ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
