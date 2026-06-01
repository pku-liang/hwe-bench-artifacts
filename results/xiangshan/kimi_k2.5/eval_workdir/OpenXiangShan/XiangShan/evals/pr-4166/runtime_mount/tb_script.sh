#!/bin/bash
set -euo pipefail

cd /home/xiangshan

TEST_NAME="newcsr_vstopei_permission"
TEST_LOG="/home/xiangshan/${TEST_NAME}.log"
TEST_FILE="/home/xiangshan/src/test/scala/xiangshan/backend/fu/NewCSR/NewCSRVstopeiPermissionTest.scala"
SHIM_FILE="/home/xiangshan/difftest/src/main/scala/DiffSyncAIAEventCompat.scala"

write_compat_shim() {
  mkdir -p "$(dirname "${SHIM_FILE}")"
  cat > "${SHIM_FILE}" <<'EOF'
package difftest

import chisel3._

// This only restores a missing difftest event type in the pinned submodule.
class DiffSyncAIAEvent extends DiffAIAXtopeiEvent {
  val hgeip = UInt(64.W)
  override val desiredCppName: String = "sync_aia"
}
EOF
}

write_test_file() {
  mkdir -p "$(dirname "${TEST_FILE}")"
  cat > "${TEST_FILE}" <<'EOF'
package xiangshan.backend.fu.NewCSR

import chisel3._
import chiseltest._
import freechips.rocketchip.rocket.CSRs
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import top.DefaultConfig
import xiangshan.{XSCoreParamsKey, XSTileKey}

class NewCSRVstopeiPermissionHarness(implicit p: Parameters) extends Module {
  private val dut = Module(new NewCSR)

  val io = IO(new Bundle {
    val reqValid = Input(Bool())
    val reqWen = Input(Bool())
    val reqRen = Input(Bool())
    val reqAddr = Input(UInt(12.W))
    val reqWdata = Input(UInt(64.W))

    val reqReady = Output(Bool())
    val respValid = Output(Bool())
    val respEXII = Output(Bool())
    val respEXVI = Output(Bool())
    val respRData = Output(UInt(64.W))
  })

  dut.io.fromTop := 0.U.asTypeOf(dut.io.fromTop)
  dut.io.in.valid := io.reqValid
  dut.io.in.bits := 0.U.asTypeOf(dut.io.in.bits)
  dut.io.in.bits.wen := io.reqWen
  dut.io.in.bits.ren := io.reqRen
  dut.io.in.bits.addr := io.reqAddr
  dut.io.in.bits.wdata := io.reqWdata
  dut.io.trapInst := 0.U.asTypeOf(dut.io.trapInst)
  dut.io.fromMem := 0.U.asTypeOf(dut.io.fromMem)
  dut.io.fromRob := 0.U.asTypeOf(dut.io.fromRob)
  dut.io.fromVecExcpMod := 0.U.asTypeOf(dut.io.fromVecExcpMod)
  dut.io.perf := 0.U.asTypeOf(dut.io.perf)
  dut.platformIRP := 0.U.asTypeOf(dut.platformIRP)
  dut.nonMaskableIRP := 0.U.asTypeOf(dut.nonMaskableIRP)
  dut.io.out.ready := true.B
  dut.io.fetchMalTval := 0.U
  dut.fromAIA := 0.U.asTypeOf(dut.fromAIA)

  io.reqReady := dut.io.in.ready
  io.respValid := dut.io.out.valid
  io.respEXII := dut.io.out.bits.EX_II
  io.respEXVI := dut.io.out.bits.EX_VI
  io.respRData := dut.io.out.bits.rData
}

class NewCSRVstopeiPermissionTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "NewCSR"

  private val defaultConfig = new DefaultConfig
  implicit private val config: Parameters = defaultConfig.alterPartial {
    case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy()
  }

  private case class Response(exII: Boolean, exVI: Boolean, rData: BigInt)

  private def issue(
    c: NewCSRVstopeiPermissionHarness,
    wen: Boolean,
    ren: Boolean,
    addr: Int,
    wdata: BigInt = 0,
  ): Response = {
    var spins = 0
    while (!c.io.reqReady.peek().litToBoolean && spins < 10) {
      c.clock.step()
      spins += 1
    }
    c.io.reqReady.expect(true.B)

    c.io.reqValid.poke(true.B)
    c.io.reqWen.poke(wen.B)
    c.io.reqRen.poke(ren.B)
    c.io.reqAddr.poke(addr.U(12.W))
    c.io.reqWdata.poke(wdata.U(64.W))
    c.clock.step()

    c.io.reqValid.poke(false.B)

    spins = 0
    while (!c.io.respValid.peek().litToBoolean && spins < 10) {
      c.clock.step()
      spins += 1
    }
    c.io.respValid.expect(true.B)

    val response = Response(
      exII = c.io.respEXII.peek().litToBoolean,
      exVI = c.io.respEXVI.peek().litToBoolean,
      rData = c.io.respRData.peek().litValue,
    )
    c.clock.step()

    c.io.reqWen.poke(false.B)
    c.io.reqRen.poke(false.B)
    c.io.reqAddr.poke(0.U)
    c.io.reqWdata.poke(0.U)

    response
  }

  it should "trap vstopei accesses when hstatus.VGEIN selects an unimplemented guest file" in {
    test(new NewCSRVstopeiPermissionHarness) { c =>
      c.io.reqValid.poke(false.B)
      c.io.reqWen.poke(false.B)
      c.io.reqRen.poke(false.B)
      c.io.reqAddr.poke(0.U)
      c.io.reqWdata.poke(0.U)

      c.reset.poke(true.B)
      c.clock.step(2)
      c.reset.poke(false.B)
      c.clock.step(1)

      val invalidVgein = 6
      val hstatusWrite = BigInt(invalidVgein) << 12

      val writeResp = issue(c, wen = true, ren = false, addr = CSRs.hstatus, wdata = hstatusWrite)
      writeResp.exII shouldBe false
      writeResp.exVI shouldBe false

      val hstatusResp = issue(c, wen = false, ren = true, addr = CSRs.hstatus)
      hstatusResp.exII shouldBe false
      hstatusResp.exVI shouldBe false
      ((hstatusResp.rData >> 12) & 0x3f) shouldBe invalidVgein

      val vstopeiResp = issue(c, wen = false, ren = true, addr = CSRs.vstopei)
      vstopeiResp.exII shouldBe true
      vstopeiResp.exVI shouldBe false
    }
  }
}
EOF
}

run_test() {
  export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
  export PATH="${JAVA_HOME}/bin:/tools/bin:/tools/mill/bin:${PATH}"
  timeout 1200s mill -i xiangshan.test.testOnly xiangshan.backend.fu.NewCSR.NewCSRVstopeiPermissionTest
}

write_compat_shim
write_test_file

status=0
run_test > "${TEST_LOG}" 2>&1 || status=$?

cat "${TEST_LOG}"
echo "HWE_BENCH_RESULTS_START"
if [ "${status}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${status}"
