#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 2

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:$PATH"
if [ -f .mill-version ]; then
  export MILL_VERSION="$(tr -d ' \t\r\n' < .mill-version)"
fi

TEST_NAME="lfst_regression"
TEST_FILE="src/test/scala/xiangshan/mem/mdp/LFSTRegressionTest.scala"
TEST_LOG="/home/xiangshan/.lfst_regression.log"

mkdir -p "$(dirname "$TEST_FILE")"
cat > "$TEST_FILE" <<'EOF'
package xiangshan.mem.mdp

import chisel3._
import chiseltest._
import chipsalliance.rocketchip.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.must.Matchers
import top.MinimalConfig
import xiangshan._

class LFSTHarness(implicit p: Parameters) extends Module {
  val io = IO(Flipped(new DispatchLFSTIO))

  val dut = Module(new LFST)
  dut.io.dispatch <> io

  dut.io.redirect.valid := false.B
  dut.io.redirect.bits := DontCare

  dut.io.storeIssue.foreach { issue =>
    issue.valid := false.B
    issue.bits := DontCare
  }

  dut.io.csrCtrl := DontCare
  dut.io.csrCtrl.lvpred_disable := false.B
  dut.io.csrCtrl.no_spec_load := false.B
  dut.io.csrCtrl.storeset_wait_store := false.B
  dut.io.csrCtrl.lvpred_timeout := 0.U
}

class LFSTRegressionTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  behavior of "LFST"

  private val baseConfig = new MinimalConfig()
  implicit val p: Parameters = baseConfig.alterPartial {
    case XSCoreParamsKey => baseConfig(XSTileKey).head
  }
  private val renameWidth = p(XSCoreParamsKey).RenameWidth

  require(renameWidth >= 2, s"LFST regression test requires RenameWidth >= 2, got $renameWidth")

  private def clearReqs(dut: LFSTHarness): Unit = {
    for (slot <- 0 until renameWidth) {
      dut.io.req(slot).valid.poke(false.B)
      dut.io.req(slot).bits.isstore.poke(false.B)
      dut.io.req(slot).bits.ssid.poke(0.U)
      dut.io.req(slot).bits.robIdx.flag.poke(false.B)
      dut.io.req(slot).bits.robIdx.value.poke(0.U)
    }
  }

  private def pokeReq(
    dut: LFSTHarness,
    slot: Int,
    isStore: Boolean,
    ssid: Int,
    robValue: Int,
    robFlag: Boolean = false
  ): Unit = {
    dut.io.req(slot).valid.poke(true.B)
    dut.io.req(slot).bits.isstore.poke(isStore.B)
    dut.io.req(slot).bits.ssid.poke(ssid.U)
    dut.io.req(slot).bits.robIdx.flag.poke(robFlag.B)
    dut.io.req(slot).bits.robIdx.value.poke(robValue.U)
  }

  private def expectRobIdx(dut: LFSTHarness, slot: Int, robValue: Int, robFlag: Boolean = false): Unit = {
    dut.io.resp(slot).bits.robIdx.flag.expect(robFlag.B)
    dut.io.resp(slot).bits.robIdx.value.expect(robValue.U)
  }

  it should "return the older same-bundle store robIdx for a dependent load" in {
    test(new LFSTHarness) { dut =>
      clearReqs(dut)

      pokeReq(dut, slot = 0, isStore = true, ssid = 5, robValue = 3)
      pokeReq(dut, slot = 1, isStore = false, ssid = 5, robValue = 9)

      dut.io.resp(0).valid.expect(true.B)
      dut.io.resp(0).bits.shouldWait.expect(false.B)
      dut.io.resp(1).valid.expect(true.B)
      dut.io.resp(1).bits.shouldWait.expect(true.B)
      expectRobIdx(dut, slot = 1, robValue = 3)
    }
  }

  it should "remember the store robIdx from the correct dispatch slot" in {
    test(new LFSTHarness) { dut =>
      clearReqs(dut)

      pokeReq(dut, slot = 0, isStore = true, ssid = 1, robValue = 2)
      pokeReq(dut, slot = 1, isStore = true, ssid = 7, robValue = 13)
      dut.clock.step()

      clearReqs(dut)
      pokeReq(dut, slot = 0, isStore = false, ssid = 7, robValue = 21)

      dut.io.resp(0).valid.expect(true.B)
      dut.io.resp(0).bits.shouldWait.expect(true.B)
      expectRobIdx(dut, slot = 0, robValue = 13)
    }
  }
}
EOF

rm -rf out "$TEST_LOG"

status=0
if mill -i XiangShan.test.testOnly xiangshan.mem.mdp.LFSTRegressionTest >"$TEST_LOG" 2>&1; then
  status=0
else
  status=$?
fi

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ -f "$TEST_LOG" ]; then
  tail -n 200 "$TEST_LOG"
fi

exit "$status"
