#!/bin/bash
set -uo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export MILL_VERSION="$(cat .mill-version)"

TEST_NAME="ftq_last_valid_mmio_commit"
TEST_FILE="src/test/scala/xiangshan/FtqCommitConditionTest.scala"

mkdir -p "$(dirname "$TEST_FILE")"
cat > "$TEST_FILE" <<'EOF'
package xiangshan

import chisel3._
import chiseltest._
import chiseltest.VerilatorBackendAnnotation
import chiseltest.simulator.VerilatorFlags
import firrtl2.options.TargetDirAnnotation
import utility.{ChiselDB, Constantin, LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey}
import xiangshan.frontend.Ftq

class FtqCommitConditionTest extends XSTester {
  private val ftqConfig = config.alterPartial {
    case LogUtilsOptionsKey => LogUtilsOptions(
      enableDebug = false,
      enablePerf = false,
      fpgaPlatform = true,
    )
    case PerfCounterOptionsKey => PerfCounterOptions(
      enablePerfPrint = false,
      enablePerfDB = false,
      perfDBHartID = 0,
    )
  }

  behavior of "Ftq"

  it should "advance mmioLastCommit when the last valid instruction in an entry commits" in {
    Constantin.init(false)
    ChiselDB.init(false)

    test(new Ftq()(ftqConfig)).withAnnotations(Seq(
      VerilatorBackendAnnotation,
      VerilatorFlags(Seq()),
      TargetDirAnnotation("./build/ftq-commit-condition")
    )) { dut =>
      def clearInputs(): Unit = {
        dut.io.fromBpu.resp.valid.poke(false.B)
        dut.io.fromIfu.pdWb.valid.poke(false.B)
        dut.io.fromBackend.redirect.valid.poke(false.B)
        dut.io.fromBackend.ftqIdxAhead.foreach(_.valid.poke(false.B))
        dut.io.fromBackend.ftqIdxSelOH.valid.poke(false.B)
        dut.io.fromBackend.rob_commits.foreach(_.valid.poke(false.B))
        dut.io.toIfu.req.ready.poke(false.B)
        dut.io.toICache.req.ready.poke(false.B)
        dut.io.toPrefetch.req.ready.poke(false.B)
        dut.io.mmioCommitRead.mmioFtqPtr.flag.poke(false.B)
        dut.io.mmioCommitRead.mmioFtqPtr.value.poke(0.U)
      }

      def enqueueEntry(): Unit = {
        clearInputs()
        dut.io.fromBpu.resp.valid.poke(true.B)
        dut.io.fromBpu.resp.bits.s1.valid(3).poke(true.B)
        dut.io.fromBpu.resp.bits.s1.pc(3).poke("h1000".U)
        dut.io.fromBpu.resp.bits.s1.ftq_idx.flag.poke(false.B)
        dut.io.fromBpu.resp.bits.s1.ftq_idx.value.poke(0.U)
        dut.io.fromBpu.resp.bits.s3.valid(3).poke(true.B)
        dut.io.fromBpu.resp.bits.s3.ftq_idx.flag.poke(false.B)
        dut.io.fromBpu.resp.bits.s3.ftq_idx.value.poke(0.U)
      }

      def writeBackTwoInstructions(): Unit = {
        clearInputs()
        dut.io.fromIfu.pdWb.valid.poke(true.B)
        dut.io.fromIfu.pdWb.bits.ftqIdx.flag.poke(false.B)
        dut.io.fromIfu.pdWb.bits.ftqIdx.value.poke(0.U)
        dut.io.fromIfu.pdWb.bits.instrRange(0).poke(true.B)
        dut.io.fromIfu.pdWb.bits.instrRange(1).poke(true.B)
        dut.io.fromIfu.pdWb.bits.pd(0).valid.poke(true.B)
        dut.io.fromIfu.pdWb.bits.pd(1).valid.poke(true.B)
      }

      def commitLastInstructionOnly(): Unit = {
        clearInputs()
        dut.io.fromBackend.rob_commits(0).valid.poke(true.B)
        dut.io.fromBackend.rob_commits(0).bits.ftqIdx.flag.poke(false.B)
        dut.io.fromBackend.rob_commits(0).bits.ftqIdx.value.poke(0.U)
        dut.io.fromBackend.rob_commits(0).bits.ftqOffset.poke(1.U)
        dut.io.fromBackend.rob_commits(0).bits.commitType.poke(0.U)
      }

      clearInputs()
      dut.clock.step()

      enqueueEntry()
      dut.clock.step()

      clearInputs()
      dut.clock.step()

      writeBackTwoInstructions()
      dut.clock.step()

      commitLastInstructionOnly()
      dut.clock.step()

      clearInputs()
      dut.clock.step()

      dut.io.mmioCommitRead.mmioLastCommit.expect(true.B)
    }
  }
}
EOF

rm -rf build/ftq-commit-condition

set +e
timeout 1200s mill -i xiangshan.test.testOnly xiangshan.FtqCommitConditionTest
status=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
elif [ "$status" -eq 124 ]; then
  echo "TEST: $TEST_NAME ... FAIL"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
