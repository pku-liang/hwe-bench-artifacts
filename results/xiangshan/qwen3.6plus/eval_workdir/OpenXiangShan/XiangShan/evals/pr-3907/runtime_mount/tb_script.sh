#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export MILL_VERSION="$(tr -d ' \t\r\n' < .mill-version)"

TEST_NAME="dret_event_virtual_mode"
TEST_FILE="src/test/scala/xiangshan/backend/fu/NewCSR/CSREvents/DretEventVirtualModeTest.scala"
LOG_FILE="/home/xiangshan/build/${TEST_NAME}.log"

mkdir -p "$(dirname "$TEST_FILE")" /home/xiangshan/build
rm -rf /home/xiangshan/out/xiangshan

cat > "$TEST_FILE" <<'EOF'
package xiangshan.backend.fu.NewCSR.CSREvents

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import xiangshan.XSTester
import xiangshan.backend.fu.NewCSR.CSRDefines.{ContextStatus, HgatpMode, PrivMode, SatpMode, VirtMode, XLENField}
import xiangshan.backend.fu.NewCSR.{DcsrCause, DcsrDebugVer}

class DretEventVirtualModeHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val prvIn = Input(UInt(2.W))
    val virtIn = Input(Bool())
    val validOut = Output(Bool())
    val prvOut = Output(UInt(2.W))
    val virtOut = Output(Bool())
  })

  val dretEvent = Module(new DretEventModule)
  val dcsr = dretEvent.in.dcsr
  val dpc = dretEvent.in.dpc
  val mstatus = dretEvent.in.mstatus
  val satp = dretEvent.in.satp
  val vsatp = dretEvent.in.vsatp
  val hgatp = dretEvent.in.hgatp

  dretEvent.valid := true.B

  dcsr.DEBUGVER := DcsrDebugVer.None
  dcsr.EBREAKVS := 0.U
  dcsr.EBREAKVU := 0.U
  dcsr.EBREAKM := 0.U
  dcsr.EBREAKS := 0.U
  dcsr.EBREAKU := 0.U
  dcsr.STEPIE := 0.U
  dcsr.STOPCOUNT := 0.U
  dcsr.STOPTIME := 0.U
  dcsr.CAUSE := DcsrCause.None
  dcsr.V := Mux(io.virtIn, VirtMode.On.asUInt, VirtMode.Off.asUInt)
  dcsr.MPRVEN := 0.U
  dcsr.NMIP := 0.U
  dcsr.STEP := 0.U
  dcsr.PRV := io.prvIn

  dpc.epc := 0.U

  mstatus.SIE := 0.U
  mstatus.MIE := 0.U
  mstatus.SPIE := 0.U
  mstatus.UBE := 0.U
  mstatus.MPIE := 0.U
  mstatus.SPP := 0.U
  mstatus.VS := ContextStatus.Off
  mstatus.MPP := PrivMode.U
  mstatus.FS := ContextStatus.Off
  mstatus.XS := 0.U
  mstatus.MPRV := 0.U
  mstatus.SUM := 0.U
  mstatus.MXR := 0.U
  mstatus.TVM := 0.U
  mstatus.TW := 0.U
  mstatus.TSR := 0.U
  mstatus.UXL := XLENField.XLEN64
  mstatus.SXL := XLENField.XLEN64
  mstatus.SBE := 0.U
  mstatus.MBE := 0.U
  mstatus.GVA := 0.U
  mstatus.MPV := VirtMode.Off
  mstatus.SD := 0.U

  satp.MODE := SatpMode.Bare
  satp.ASID := 0.U
  satp.PPN := 0.U

  vsatp.MODE := SatpMode.Bare
  vsatp.ASID := 0.U
  vsatp.PPN := 0.U

  hgatp.MODE := HgatpMode.Bare
  hgatp.VMID := 0.U
  hgatp.PPN := 0.U

  io.validOut := dretEvent.out.privState.valid
  io.prvOut := dretEvent.out.privState.bits.PRVM.asUInt
  io.virtOut := dretEvent.out.privState.bits.V.asBool
}

class DretEventVirtualModeTest extends XSTester {
  behavior of "DretEventModule"

  it should "clear virtual mode when dret returns to M mode" in {
    test(new DretEventVirtualModeHarness()(config)) { dut =>
      dut.io.prvIn.poke(PrivMode.M.litValue.U)
      dut.io.virtIn.poke(true.B)
      dut.io.validOut.expect(true.B)
      dut.io.prvOut.expect(PrivMode.M.litValue.U)
      dut.io.virtOut.expect(false.B)

      dut.io.prvIn.poke(PrivMode.S.litValue.U)
      dut.io.virtIn.poke(true.B)
      dut.io.prvOut.expect(PrivMode.S.litValue.U)
      dut.io.virtOut.expect(true.B)
    }
  }
}
EOF

echo "HWE_BENCH_RESULTS_START"
if timeout 1200s mill -i xiangshan.test.testOnly xiangshan.backend.fu.NewCSR.CSREvents.DretEventVirtualModeTest >"$LOG_FILE" 2>&1; then
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  status=$?
  echo "TEST: ${TEST_NAME} ... FAIL"
  tail -n 200 "$LOG_FILE" || true
  echo "HWE_BENCH_RESULTS_END"
  exit "$status"
fi
