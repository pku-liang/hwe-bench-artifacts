#!/bin/bash
set -uo pipefail

cd /home/xiangshan

TEST_NAME="fma_rm_handoff"
WORK_DIR="/home/xiangshan/.tb_fma_rm"
TEST_SRC="src/test/scala/xiangshan/backend/fu/fpu/FmaRmSpec.scala"
FIXED_FMUL="${WORK_DIR}/FMUL.fixed.scala"
TRY1_LOG="${WORK_DIR}/try1.log"
TRY2_LOG="${WORK_DIR}/try2.log"

mkdir -p "${WORK_DIR}" "$(dirname "${TEST_SRC}")"

cat > "${TEST_SRC}" <<'EOF'
package xiangshan.backend.fu.fpu

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import top.DefaultConfig
import xiangshan.{MicroOp, Redirect, XSCoreParamsKey, XSTileKey}

class FmaRmHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val issue = Input(Bool())
    val rm = Input(UInt(3.W))
    val src = Input(Vec(3, UInt(64.W)))
    val outValid = Output(Bool())
    val outData = Output(UInt(64.W))
  })

  val dut = Module(new FMA)
  val uop = WireInit(0.U.asTypeOf(new MicroOp))
  uop.ctrl.fpu.typeTagIn := FPU.S
  uop.ctrl.fpu.typeTagOut := FPU.S
  uop.ctrl.fpu.isAddSub := false.B
  uop.ctrl.fpu.fmaCmd := 0.U
  uop.ctrl.fpu.ren3 := true.B
  uop.ctrl.fpu.wflags := true.B
  uop.ctrl.fpu.fpWen := true.B

  dut.io.in.valid := io.issue
  dut.io.in.bits.src := io.src
  dut.io.in.bits.uop := uop
  dut.rm := io.rm
  dut.io.out.ready := true.B

  dut.io.redirectIn.valid := false.B
  dut.io.redirectIn.bits := 0.U.asTypeOf(new Redirect)

  dut.midResult.in.valid := false.B
  dut.midResult.in.bits := 0.U.asTypeOf(new FMAMidResult)
  dut.midResult.waitForAdd := false.B

  io.outValid := dut.io.out.valid
  io.outData := dut.io.out.bits.data
}

class FmaRmSpec extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "FMA rounding mode retention"

  val defaultConfig = new DefaultConfig
  implicit val config: Parameters = defaultConfig.alterPartial({
    case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy(IssQueSize = 12)
  })

  private def box32(bits: Int): BigInt = {
    (BigInt("ffffffff", 16) << 32) | BigInt(bits & 0xffffffffL)
  }

  it should "keep the issued rm after the mul-to-add handoff" in {
    val one = box32(java.lang.Float.floatToRawIntBits(1.0f))
    val addend = box32(java.lang.Float.floatToRawIntBits(java.lang.Math.scalb(1.5f, -24)))

    test(new FmaRmHarness) { dut =>
      // Issue a positive FMA under RDN, then change the external rm to RUP.
      // The buggy pipeline re-samples the newer rm when the mul result reaches add.
      dut.io.issue.poke(false.B)
      dut.io.rm.poke(2.U)
      dut.io.src.foreach(_.poke(0.U))
      dut.clock.step()

      dut.io.issue.poke(true.B)
      dut.io.rm.poke(2.U)
      dut.io.src(0).poke(one.U(64.W))
      dut.io.src(1).poke(one.U(64.W))
      dut.io.src(2).poke(addend.U(64.W))
      dut.clock.step()

      dut.io.issue.poke(false.B)
      dut.io.rm.poke(3.U)
      dut.io.src.foreach(_.poke(0.U))

      var waited = 0
      while (!dut.io.outValid.peek().litToBoolean && waited < 10) {
        dut.clock.step()
        waited += 1
      }
      dut.io.outValid.expect(true.B)

      // One more cycle exposes the post-add result at this interface boundary.
      dut.clock.step()
      dut.io.outData.expect(one.U(64.W))
    }
  }
}
EOF

run_case() {
  local log_file="$1"
  set +e
  mill -i xiangshan[chisel3].test.testOnly xiangshan.backend.fu.fpu.FmaRmSpec 2>&1 | tee "${log_file}"
  local status=${PIPESTATUS[0]}
  set -e
  return "${status}"
}

status=1
retry_with_fixed_fmul=0

if run_case "${TRY1_LOG}"; then
  status=0
else
  status=$?
  if rg -q 'value rm is not a member of fudian\.FMULToFADD|value rm is not a member of xiangshan\.backend\.fu\.fpu\.FMAMidResult' "${TRY1_LOG}"; then
    if [[ ! -f "${FIXED_FMUL}" ]]; then
      echo "[ERROR] Missing ${FIXED_FMUL}"
      status=1
    else
      cp "${FIXED_FMUL}" fudian/src/main/scala/fudian/FMUL.scala
      retry_with_fixed_fmul=1
      if run_case "${TRY2_LOG}"; then
        status=0
      else
        status=$?
      fi
    fi
  fi
fi

if [[ "${retry_with_fixed_fmul}" -eq 1 ]]; then
  echo "[INFO] Retried with synced fudian/FMUL.scala"
fi

echo "HWE_BENCH_RESULTS_START"
if [[ "${status}" -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${status}"
