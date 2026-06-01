#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
if [[ -f .mill-version ]]; then
  export MILL_VERSION="$(tr -d ' \t\r\n' < .mill-version)"
fi
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"

for d in "$JAVA_HOME/bin" /tools/bin /tools/mill/bin "$VERILATOR_ROOT/bin" "$RISCV_HOME/bin"; do
  if [[ -d "$d" && ":$PATH:" != *":$d:"* ]]; then
    export PATH="$d:$PATH"
  fi
done

TEST_NAME="csrpermit_vstimecmp_exii"
TEST_CLASS="xiangshan.backend.fu.NewCSR.CSRPermitModuleRegressionTest"
TEST_SRC="src/test/scala/xiangshan/backend/fu/NewCSR/CSRPermitModuleRegressionTest.scala"
RUN_LOG="/home/xiangshan/csrpermit_regression_test.log"
STATUS=0

mkdir -p "$(dirname "$TEST_SRC")"
rm -rf /home/xiangshan/out

cat > "$TEST_SRC" <<'EOF'
package xiangshan.backend.fu.NewCSR

import chisel3._
import chiseltest._
import freechips.rocketchip.rocket.CSRs
import org.scalatest.flatspec.AnyFlatSpec

class CSRPermitModuleHarness extends Module {
  val io = IO(new Bundle {
    val ren = Input(Bool())
    val wen = Input(Bool())
    val addr = Input(UInt(12.W))
    val privPRVM = Input(UInt(2.W))
    val privV = Input(UInt(1.W))
    val mcounteren = Input(UInt(32.W))
    val menvcfg = Input(UInt(64.W))
    val exII = Output(Bool())
  })

  val dut = Module(new CSRPermitModule)

  dut.io.in.csrAccess.ren := io.ren
  dut.io.in.csrAccess.wen := io.wen
  dut.io.in.csrAccess.addr := io.addr
  dut.io.in.privState.PRVM := io.privPRVM
  dut.io.in.privState.V := io.privV
  dut.io.in.debugMode := false.B
  dut.io.in.mnret := false.B
  dut.io.in.mret := false.B
  dut.io.in.sret := false.B
  dut.io.in.dret := false.B
  dut.io.in.csrIsCustom := false.B

  dut.io.in.status.tsr := false.B
  dut.io.in.status.vtsr := false.B
  dut.io.in.status.tvm := false.B
  dut.io.in.status.vtvm := false.B
  dut.io.in.status.mcounteren := io.mcounteren
  dut.io.in.status.hcounteren := "hffff_ffff".U
  dut.io.in.status.scounteren := "hffff_ffff".U
  dut.io.in.status.menvcfg := io.menvcfg
  dut.io.in.status.henvcfg := (BigInt(1) << 63).U(64.W)
  dut.io.in.status.mstatusFSOff := false.B
  dut.io.in.status.vsstatusFSOff := false.B
  dut.io.in.status.mstatusVSOff := false.B
  dut.io.in.status.vsstatusVSOff := false.B
  dut.io.in.status.mstateen0.JVT := 0.U
  dut.io.in.status.mstateen0.FCSR := 0.U
  dut.io.in.status.mstateen0.C := 1.U
  dut.io.in.status.mstateen0.SE0 := 1.U
  dut.io.in.status.mstateen0.ENVCFG := 1.U
  dut.io.in.status.mstateen0.CSRIND := 1.U
  dut.io.in.status.mstateen0.AIA := 1.U
  dut.io.in.status.mstateen0.IMSIC := 1.U
  dut.io.in.status.mstateen0.CONTEXT := 0.U
  dut.io.in.status.mstateen0.P1P13 := 0.U
  dut.io.in.status.hstateen0.JVT := 0.U
  dut.io.in.status.hstateen0.FCSR := 0.U
  dut.io.in.status.hstateen0.C := 1.U
  dut.io.in.status.hstateen0.SE0 := 1.U
  dut.io.in.status.hstateen0.ENVCFG := 1.U
  dut.io.in.status.hstateen0.CSRIND := 1.U
  dut.io.in.status.hstateen0.AIA := 1.U
  dut.io.in.status.hstateen0.IMSIC := 1.U
  dut.io.in.status.hstateen0.CONTEXT := 0.U
  dut.io.in.status.sstateen0.JVT := 0.U
  dut.io.in.status.sstateen0.FCSR := 0.U
  dut.io.in.status.sstateen0.C := 1.U

  dut.io.in.aia.miselectIsIllegal := false.B
  dut.io.in.aia.siselectIsIllegal := false.B
  dut.io.in.aia.vsiselectIsIllegal := false.B
  dut.io.in.aia.siselect := 0.U
  dut.io.in.aia.vsiselect := 0.U
  dut.io.in.aia.mvienSEIE := false.B
  dut.io.in.aia.hvictlVTI := false.B

  io.exII := dut.io.out.EX_II
}

class CSRPermitModuleRegressionTest extends AnyFlatSpec with ChiselScalatestTester {
  behavior of "CSRPermitModule"

  it should "raise EX_II for non-M vstimecmp access when mcounteren.TM is clear" in {
    test(new CSRPermitModuleHarness) { dut =>
      dut.io.ren.poke(true.B)
      dut.io.wen.poke(false.B)
      dut.io.addr.poke(CSRs.vstimecmp.U)
      dut.io.privPRVM.poke(1.U)
      dut.io.privV.poke(1.U)
      dut.io.mcounteren.poke("hffff_fffd".U(32.W))
      dut.io.menvcfg.poke((BigInt(1) << 63).U(64.W))
      dut.clock.step()
      dut.io.exII.expect(true.B)

      dut.io.privPRVM.poke(3.U)
      dut.io.privV.poke(0.U)
      dut.clock.step()
      dut.io.exII.expect(false.B)
    }
  }
}
EOF

mill -i xiangshan.test.testOnly "$TEST_CLASS" >"$RUN_LOG" 2>&1
STATUS=$?

echo "HWE_BENCH_RESULTS_START"
if [[ $STATUS -eq 0 ]]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

cat "$RUN_LOG"
exit $STATUS
