#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
export MILL_VERSION="$(cat .mill-version)"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"

apply_fix_compat_patch() {
  if grep -q 'class FullBranchPrediction(val isNotS3: Boolean)' src/main/scala/xiangshan/frontend/FrontendBundle.scala; then
    python - <<'PY'
from pathlib import Path

path = Path("/home/xiangshan/src/main/scala/xiangshan/frontend/FauFTB.scala")
text = path.read_text()
old = "  val s1_possible_full_preds = Wire(Vec(numWays, new FullBranchPrediction))"
new = "  val s1_possible_full_preds = Wire(Vec(numWays, new FullBranchPrediction(isNotS3 = true)))"
if old in text:
    path.write_text(text.replace(old, new))
PY
  fi
}

write_test() {
  mkdir -p src/test/scala/xiangshan/frontend
  cat > src/test/scala/xiangshan/frontend/S3FallThroughErrTargetTest.scala <<'EOF'
package xiangshan.frontend

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import xiangshan.XSTester

class S3FallThroughErrHarness(implicit val p: Parameters) extends Module with HasBPUConst {
  val io = IO(new Bundle {
    val pc = Input(UInt(VAddrBits.W))
    val s1Target = Output(UInt(VAddrBits.W))
    val s3Target = Output(UInt(VAddrBits.W))
  })

  val takenTarget = "h1000".U(VAddrBits.W)
  val fallThroughTarget = "h1080".U(VAddrBits.W)
  val resp = Wire(new BranchPredictionResp)

  resp := 0.U.asTypeOf(resp)
  for (i <- 0 until numDup) {
    resp.s1.pc(i) := io.pc
    resp.s3.pc(i) := io.pc
  }

  def programPrediction(fp: FullBranchPrediction): Unit = {
    fp.hit := true.B
    fp.slot_valids.foreach(_ := false.B)
    fp.slot_valids.head := true.B
    fp.br_taken_mask.foreach(_ := false.B)
    fp.br_taken_mask.head := true.B
    fp.targets.foreach(_ := 0.U)
    fp.targets.head := takenTarget
    fp.fallThroughAddr := fallThroughTarget
    fp.fallThroughErr := true.B
  }

  programPrediction(resp.s1.full_pred(0))
  programPrediction(resp.s3.full_pred(0))

  io.s1Target := resp.s1.getTarget(0)
  io.s3Target := resp.s3.getTarget(0)
}

class S3FallThroughErrTargetTest extends XSTester {
  behavior of "BranchPredictionResp"

  it should "use the sequential next block in s3 when fallThroughErr is high" in {
    test(new S3FallThroughErrHarness()(config)) { dut =>
      dut.io.pc.poke("h80000000".U)
      dut.clock.step()
      dut.io.s1Target.expect("h1000".U)
      dut.io.s3Target.expect("h80000020".U)
    }
  }
}
EOF
}

rm -rf out
apply_fix_compat_patch
write_test

status=0
timeout 1200s mill -i xiangshan.test.testOnly xiangshan.frontend.S3FallThroughErrTargetTest
status=$?

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: s3_fallthrough_target ... PASS"
else
  echo "TEST: s3_fallthrough_target ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
