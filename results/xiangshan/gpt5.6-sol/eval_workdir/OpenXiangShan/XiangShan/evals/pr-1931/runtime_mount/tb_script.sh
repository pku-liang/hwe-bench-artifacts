#!/bin/bash
set -u
set -o pipefail

cd /home/xiangshan || exit 2

if [[ -f /etc/xiangshan_tools_path.sh ]]; then
  source /etc/xiangshan_tools_path.sh
fi

export NOOP_HOME="${NOOP_HOME:-/home/xiangshan}"
export XIANGSHAN_HOME="${XIANGSHAN_HOME:-/home/xiangshan}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export PATH="$JAVA_HOME/bin:$VERILATOR_ROOT/bin:$PATH"
if [[ -f .mill-version ]]; then
  MILL_VERSION="$(cat .mill-version)"
  export MILL_VERSION
fi

TEST_NAME="ftq_skip_empty_redirected_entry"
TEST_CLASS="xiangshan.Ftq1931RegressionTest"
RUN_LOG="/home/xiangshan/ftq1931_regression.log"
TEST_DIR="/home/xiangshan/test_run_dir"
TEST_FILE="src/test/scala/xiangshan/Ftq1931RegressionTest.scala"
STUB_FILE="src/test/resources/ftqtable_stub.cpp"

mkdir -p src/test/scala/xiangshan src/test/resources
rm -rf "$TEST_DIR"

cat > "$STUB_FILE" <<'EOF'
extern "C" void FTQTable0_write(long long predStage, long long isTaken, long long misPred, long long isRet, long long isCall, long long isJmp, long long isBr, long long target, long long pc, long long stamp, const char* site) {}
EOF

cat > "$TEST_FILE" <<'EOF'
package xiangshan

import chisel3._
import chiseltest._
import chiseltest.simulator.VerilatorFlags
import org.scalatest.matchers.should.Matchers
import xiangshan.frontend.{BrType, Ftq}

class Ftq1931RegressionTest extends XSTester with Matchers {
  behavior of "Ftq PR1931 regression"

  it should "skip an empty redirected entry and commit the following taken entry" in {
    test(new Ftq()(config)).withAnnotations(Seq(
      VerilatorBackendAnnotation,
      VerilatorFlags(Seq("--exe", "/home/xiangshan/src/test/resources/ftqtable_stub.cpp"))
    )) { dut =>
      def zeroData(x: Data): Unit = x match {
        case r: Record => r.elements.values.foreach(zeroData)
        case v: Vec[_] => v.getElements.foreach(zeroData)
        case b: Bool => b.poke(false.B)
        case u: UInt => u.poke(0.U)
        case s: SInt => s.poke(0.S)
        case _ => throw new IllegalArgumentException("unsupported data")
      }

      val lastOffset = ((1 << dut.io.fromBackend.redirect.bits.ftqOffset.getWidth) - 1).U
      val lastIndex = lastOffset.litValue.toInt
      val entry0Pc = "h1000".U
      val entry1Pc = "h2000".U
      val entry1Target = "h4000".U

      def clearInputs(): Unit = {
        dut.io.fromBpu.resp.valid.poke(false.B)
        zeroData(dut.io.fromBpu.resp.bits)
        dut.io.fromIfu.pdWb.valid.poke(false.B)
        zeroData(dut.io.fromIfu.pdWb.bits)
        dut.io.fromBackend.redirect.valid.poke(false.B)
        zeroData(dut.io.fromBackend.redirect.bits)
        dut.io.fromBackend.rob_commits.foreach { c =>
          c.valid.poke(false.B)
          zeroData(c.bits)
        }
        dut.io.toIfu.req.ready.poke(false.B)
        dut.io.toICache.req.ready.poke(false.B)
        dut.io.toPrefetch.req.ready.poke(false.B)
        zeroData(dut.io.mmioCommitRead.mmioFtqPtr)
      }

      def enqueueEntry(ftqIdx: Int, pc: UInt, taken: Boolean, target: UInt): Unit = {
        dut.io.fromBpu.resp.valid.poke(true.B)
        for (stage <- Seq(dut.io.fromBpu.resp.bits.s1, dut.io.fromBpu.resp.bits.s3)) {
          stage.valid.poke(true.B)
          stage.pc.poke(pc)
          stage.ftq_idx.flag.poke(false.B)
          stage.ftq_idx.value.poke(ftqIdx.U)
          stage.full_pred.hit.poke(taken.B)
          if (taken) {
            stage.full_pred.slot_valids.last.poke(true.B)
            stage.full_pred.offsets.last.poke(lastOffset)
            stage.full_pred.targets.last.poke(target)
            stage.full_pred.is_jal.poke(true.B)
          }
        }
      }

      def redirectEntry(ftqIdx: Int): Unit = {
        dut.io.fromBackend.redirect.valid.poke(true.B)
        dut.io.fromBackend.redirect.bits.ftqIdx.flag.poke(false.B)
        dut.io.fromBackend.redirect.bits.ftqIdx.value.poke(ftqIdx.U)
        dut.io.fromBackend.redirect.bits.ftqOffset.poke(lastOffset)
        dut.io.fromBackend.redirect.bits.level.poke(RedirectLevel.flushAfter)
        dut.io.fromBackend.redirect.bits.cfiUpdate.taken.poke(false.B)
        dut.io.fromBackend.redirect.bits.cfiUpdate.target.poke("h3000".U)
        dut.io.fromBackend.redirect.bits.cfiUpdate.isMisPred.poke(true.B)
      }

      def writeBackTakenEntry1(): Unit = {
        dut.io.fromIfu.pdWb.valid.poke(true.B)
        dut.io.fromIfu.pdWb.bits.ftqIdx.flag.poke(false.B)
        dut.io.fromIfu.pdWb.bits.ftqIdx.value.poke(1.U)
        dut.io.fromIfu.pdWb.bits.pc(lastIndex).poke(entry1Pc)
        dut.io.fromIfu.pdWb.bits.pd(lastIndex).valid.poke(true.B)
        dut.io.fromIfu.pdWb.bits.pd(lastIndex).isRVC.poke(false.B)
        dut.io.fromIfu.pdWb.bits.pd(lastIndex).brType.poke(BrType.jal)
        dut.io.fromIfu.pdWb.bits.instrRange(lastIndex).poke(true.B)
        dut.io.fromIfu.pdWb.bits.cfiOffset.valid.poke(true.B)
        dut.io.fromIfu.pdWb.bits.cfiOffset.bits.poke(lastOffset)
        dut.io.fromIfu.pdWb.bits.target.poke(entry1Target)
        dut.io.fromIfu.pdWb.bits.jalTarget.poke(entry1Target)
      }

      def commitTakenEntry1(): Unit = {
        dut.io.fromBackend.rob_commits(0).valid.poke(true.B)
        dut.io.fromBackend.rob_commits(0).bits.ftqIdx.flag.poke(false.B)
        dut.io.fromBackend.rob_commits(0).bits.ftqIdx.value.poke(1.U)
        dut.io.fromBackend.rob_commits(0).bits.ftqOffset.poke(lastOffset)
        dut.io.fromBackend.rob_commits(0).bits.commitType.poke(0.U)
      }

      clearInputs()
      dut.clock.step()

      clearInputs()
      enqueueEntry(0, entry0Pc, taken = false, target = 0.U)
      dut.clock.step()

      clearInputs()
      dut.clock.step()

      clearInputs()
      redirectEntry(0)
      dut.clock.step()

      clearInputs()
      dut.clock.step()

      clearInputs()
      enqueueEntry(1, entry1Pc, taken = true, target = entry1Target)
      dut.clock.step()

      clearInputs()
      dut.clock.step()

      clearInputs()
      writeBackTakenEntry1()
      dut.clock.step()

      clearInputs()
      dut.clock.step()

      clearInputs()
      commitTakenEntry1()
      dut.clock.step()

      var sawUpdate = false
      for (_ <- 0 until 6) {
        clearInputs()
        sawUpdate ||= dut.io.toBpu.update.valid.peek().litToBoolean
        dut.clock.step()
      }

      sawUpdate shouldBe true
    }
  }
}
EOF

status=0
timeout 1200s mill -i XiangShan.test.testOnly "$TEST_CLASS" >"$RUN_LOG" 2>&1 || status=$?

echo "HWE_BENCH_RESULTS_START"
if [[ "$status" -eq 0 ]]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

cat "$RUN_LOG"
exit "$status"
