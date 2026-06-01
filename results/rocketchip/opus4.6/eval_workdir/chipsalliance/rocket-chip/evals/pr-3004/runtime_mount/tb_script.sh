#!/bin/bash
set -u

cd /home/rocket-chip || exit 1

TEST_NAME="frontend_progress_quiesce"
WORKDIR="/home/rocket-chip/.hwe-bench-pr3004"
SCALA_FILE="src/main/scala/unittest/FrontendProgressUnitTest.scala"
RUNNER_FILE="frontend_progress_runner.cpp"
BUILD_DIR="frontend-progress-build"
OBJ_DIR="frontend-progress-obj"

write_sources() {
  cat > "$SCALA_FILE" <<'EOF'
package freechips.rocketchip.unittest

import Chisel._
import freechips.rocketchip.config.{Config, Parameters}
import freechips.rocketchip.diplomacy.{AddressSet, BundleBridgeSource, LazyModule, LazyModuleImp, ValName}
import freechips.rocketchip.prci.ClockSinkParameters
import freechips.rocketchip.rocket._
import freechips.rocketchip.system.DefaultConfig
import freechips.rocketchip.tile._
import freechips.rocketchip.tilelink._

case class FrontendProgressTileParams(
  core: RocketCoreParams = RocketCoreParams(
    useHypervisor = true,
    useCompressed = false,
    useAtomics = false,
    useDebug = false,
    fpu = None,
    nPMPs = 0),
  icache: Option[ICacheParams] = Some(ICacheParams(
    nTLBSets = 1,
    nTLBWays = 1,
    nTLBBasePageSectors = 1,
    nTLBSuperpages = 1)),
  dcache: Option[DCacheParams] = Some(DCacheParams()),
  btb: Option[BTBParams] = None,
  hartId: Int = 0,
  beuAddr: Option[BigInt] = None,
  blockerCtrlAddr: Option[BigInt] = None,
  name: Option[String] = Some("frontend-progress-test"),
  clockSinkParams: ClockSinkParameters = ClockSinkParameters()
) extends TileParams

class FrontendProgressHarness private (
  private val tileParams: FrontendProgressTileParams,
  private val visibilityNode: TLEphemeralNode
)(implicit p: Parameters) extends LazyModule()(p) {
  private val resetVectorSource = BundleBridgeSource[UInt]()
  private val xbar = LazyModule(new TLXbar)
  private val ram = LazyModule(new TLRAM(AddressSet(0x0, 0x1ffff), beatBytes = 4))
  private val frontend = LazyModule(new Frontend(tileParams.icache.get, 0))

  ram.node := TLFragmenter(4, 64) := xbar.node
  xbar.node := visibilityNode := frontend.masterNode
  frontend.resetVectorSinkNode := resetVectorSource

  lazy val module = new LazyModuleImp(this) with UnitTestModule {
    resetVectorSource.bundle := 0.U

    val dut = frontend.module
    val started = RegInit(false.B)
    when (io.start) { started := true.B }

    val sIdle :: sIssue :: sWaitReq :: sGap :: sDone :: Nil = Enum(UInt(), 5)
    val state = RegInit(sIdle)
    val requestIdx = RegInit(0.U(3.W))
    val gapCycles = RegInit(0.U(3.W))
    val quiesce = RegInit(false.B)
    val quiesceCycles = RegInit(0.U(6.W))
    val watchdog = RegInit(0.U(8.W))

    when (started && state =/= sDone) { watchdog := watchdog + 1.U }
    assert(watchdog =/= 250.U, "Frontend progress test timed out")

    val issueReq = started && state === sIssue
    val requestPc = (requestIdx + 1.U) << 12

    dut.io.cpu.might_request := started
    dut.io.cpu.req.valid := issueReq
    dut.io.cpu.req.bits.pc := requestPc
    dut.io.cpu.req.bits.speculative := true.B
    dut.io.cpu.sfence.valid := false.B
    dut.io.cpu.sfence.bits := 0.U.asTypeOf(dut.io.cpu.sfence.bits)
    dut.io.cpu.resp.ready := true.B
    dut.io.cpu.btb_update.valid := false.B
    dut.io.cpu.btb_update.bits := 0.U.asTypeOf(dut.io.cpu.btb_update.bits)
    dut.io.cpu.bht_update.valid := false.B
    dut.io.cpu.bht_update.bits := 0.U.asTypeOf(dut.io.cpu.bht_update.bits)
    dut.io.cpu.ras_update.valid := false.B
    dut.io.cpu.ras_update.bits := 0.U.asTypeOf(dut.io.cpu.ras_update.bits)
    dut.io.cpu.flush_icache := false.B
    dut.io.cpu.elements.get("progress").foreach { _.asUInt := 0.U }

    val ptwRespPte = Wire(new PTE)
    ptwRespPte := 0.U.asTypeOf(new PTE)
    ptwRespPte.v := true.B
    ptwRespPte.r := true.B
    ptwRespPte.w := true.B
    ptwRespPte.x := true.B
    ptwRespPte.a := true.B
    ptwRespPte.d := true.B
    ptwRespPte.ppn := (requestIdx + 1.U).pad(ptwRespPte.ppn.getWidth)

    val realPtwReq = dut.io.ptw.req.fire() && dut.io.ptw.req.bits.valid
    val sendResp = RegNext(realPtwReq, false.B)
    val replayResp = dut.io.cpu.resp.fire() && dut.io.cpu.resp.bits.replay

    when (!quiesce && replayResp && requestIdx >= 2.U) {
      quiesce := true.B
      quiesceCycles := 0.U
    }

    when (quiesce) {
      quiesceCycles := quiesceCycles + 1.U
      assert(!realPtwReq, "Frontend sent another speculative PTW request after replay started")
      when (quiesceCycles === 20.U) { state := sDone }
    }

    dut.io.ptw.req.ready := true.B
    dut.io.ptw.resp.valid := sendResp
    dut.io.ptw.resp.bits := 0.U.asTypeOf(dut.io.ptw.resp.bits)
    dut.io.ptw.resp.bits.hx := true.B
    dut.io.ptw.resp.bits.hr := true.B
    dut.io.ptw.resp.bits.hw := true.B
    dut.io.ptw.resp.bits.pte := ptwRespPte
    dut.io.ptw.resp.bits.level := 2.U
    dut.io.ptw.resp.bits.homogeneous := true.B
    dut.io.ptw.resp.bits.gpa.valid := false.B
    dut.io.ptw.resp.bits.gpa.bits := 0.U
    dut.io.ptw.resp.bits.gpa_is_pte := false.B

    dut.io.ptw.ptbr := 0.U.asTypeOf(dut.io.ptw.ptbr)
    dut.io.ptw.ptbr.mode := 8.U
    dut.io.ptw.hgatp := 0.U.asTypeOf(dut.io.ptw.hgatp)
    dut.io.ptw.hgatp.mode := 8.U
    dut.io.ptw.vsatp := 0.U.asTypeOf(dut.io.ptw.vsatp)
    dut.io.ptw.vsatp.mode := 8.U
    dut.io.ptw.status := 0.U.asTypeOf(dut.io.ptw.status)
    dut.io.ptw.status.prv := PRV.S.U
    dut.io.ptw.status.v := true.B
    dut.io.ptw.hstatus := 0.U.asTypeOf(dut.io.ptw.hstatus)
    dut.io.ptw.gstatus := 0.U.asTypeOf(dut.io.ptw.gstatus)
    dut.io.ptw.customCSRs := 0.U.asTypeOf(dut.io.ptw.customCSRs)
    dut.io.ptw.pmp.foreach { _ := 0.U.asTypeOf(new PMP) }

    switch (state) {
      is (sIdle) {
        when (started) { state := sIssue }
      }
      is (sIssue) {
        state := sWaitReq
      }
      is (sWaitReq) {
        when (realPtwReq) {
          requestIdx := requestIdx + 1.U
          gapCycles := 0.U
          state := sGap
        }
      }
      is (sGap) {
        gapCycles := gapCycles + 1.U
        when (gapCycles === 3.U) { state := sIssue }
      }
    }

    io.finished := state === sDone
  }
}

object FrontendProgressHarness {
  def apply(): FrontendProgressHarness = {
    val tileParams = FrontendProgressTileParams()
    val visibilityNode = TLEphemeralNode()(ValName("frontend_progress_visibility"))
    implicit val p: Parameters = (new DefaultConfig).alterMap(Map(
      TileKey -> tileParams,
      TileVisibilityNodeKey -> visibilityNode,
      LookupByHartId -> HartsWontDeduplicate(tileParams)))
    implicit val valName: ValName = ValName("frontend_progress_harness")
    LazyModule(new FrontendProgressHarness(tileParams, visibilityNode))
  }
}

class FrontendProgressTest(timeout: Int = 5000)(implicit p: Parameters) extends UnitTest(timeout) {
  val dut = Module(FrontendProgressHarness().module)
  dut.io.start := io.start
  io.finished := dut.io.finished
}

class FrontendProgressUnitTestConfig extends Config((site, here, up) => {
  case UnitTests => (q: Parameters) => {
    implicit val p: Parameters = q
    Seq(Module(new FrontendProgressTest))
  }
})
EOF

  cat > "$RUNNER_FILE" <<'EOF'
#include "VTestHarness.h"
#include "verilated.h"

#include <cstdint>
#include <cstdio>

static void step(VTestHarness& top, bool reset) {
  top.reset = reset;
  top.clock = 0;
  top.eval();
  top.clock = 1;
  top.eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  VTestHarness top;

  step(top, true);
  step(top, false);
  step(top, true);
  for (int i = 0; i < 10; ++i) {
    step(top, true);
  }

  const std::uint64_t max_cycles = 2000;
  for (std::uint64_t cycle = 0; cycle < max_cycles; ++cycle) {
    if (Verilated::gotFinish()) {
      std::fprintf(stderr, "simulation finished early at cycle %llu\n",
        static_cast<unsigned long long>(cycle));
      return 1;
    }
    if (top.io_success) {
      return 0;
    }
    step(top, false);
  }

  std::fprintf(stderr, "timeout waiting for io_success\n");
  return 2;
}
EOF
}

run_inner() {
  mkdir -p "$WORKDIR" /home/rocket-chip/.coursier-cache /home/rocket-chip/.ivy2
  export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
  export PATH="$JAVA_HOME/bin:$PATH"
  export COURSIER_CACHE=/home/rocket-chip/.coursier-cache
  export IVY_HOME=/home/rocket-chip/.ivy2

  ln -sf /tools/verilator/share/verilator/bin/verilator_includer /tools/verilator/bin/verilator_includer

  write_sources
  rm -rf "$BUILD_DIR" "$OBJ_DIR"
  mkdir -p "$BUILD_DIR"

  java -Xmx2G -Xss8M -jar sbt-launch.jar assembly >/dev/null
  java -Xmx2G -Xss8M -cp rocketchip.jar \
    freechips.rocketchip.unittest.Generator \
    -td "$BUILD_DIR" \
    -T freechips.rocketchip.unittest.TestHarness \
    -C freechips.rocketchip.unittest.FrontendProgressUnitTestConfig >/dev/null

  java -Xmx2G -Xss8M -cp rocketchip.jar \
    firrtl.stage.FirrtlMain \
    -i "$BUILD_DIR/freechips.rocketchip.unittest.FrontendProgressUnitTestConfig.fir" \
    -o "$BUILD_DIR/TestHarness.v" \
    -X verilog \
    --infer-rw TestHarness \
    --repl-seq-mem \
    -c:TestHarness:-o:"$BUILD_DIR/TestHarness.conf" \
    -faf "$BUILD_DIR/TestHarness.anno.json" \
    -td "$BUILD_DIR/TestHarness" \
    -fct firrtl.passes.InlineInstances >/dev/null

  ./scripts/vlsi_mem_gen "$BUILD_DIR/TestHarness/frontend-progress-build/TestHarness.conf" > "$BUILD_DIR/TestHarness.behav_srams.v"

  export VERILATOR_ROOT=/tools/verilator
  /tools/verilator/bin/verilator \
    --cc --exe --assert -O3 \
    --top-module TestHarness \
    -Mdir "$OBJ_DIR" \
    "$BUILD_DIR/TestHarness/frontend-progress-build/TestHarness.v" \
    "$BUILD_DIR/TestHarness.behav_srams.v" \
    "$BUILD_DIR/TestHarness/plusarg_reader.v" \
    "$RUNNER_FILE" >/dev/null

  g++ \
    -I"$OBJ_DIR" \
    -I/tools/verilator/include \
    -I/tools/verilator/include/vltstd \
    -std=gnu++14 -Os \
    "$RUNNER_FILE" \
    /tools/verilator/include/verilated.cpp \
    "$OBJ_DIR/VTestHarness.cpp" \
    "$OBJ_DIR/VTestHarness___024root.cpp" \
    "$OBJ_DIR/VTestHarness__ConstPool_0.cpp" \
    "$OBJ_DIR/VTestHarness___024root__Slow.cpp" \
    "$OBJ_DIR/VTestHarness__Syms.cpp" \
    -o "$OBJ_DIR/VTestHarness_manual"

  "./$OBJ_DIR/VTestHarness_manual"
}

status="FAIL"
rc=1

if timeout 1200 bash -lc "$(declare -f write_sources); $(declare -f run_inner); cd /home/rocket-chip || exit 1; TEST_NAME='$TEST_NAME'; WORKDIR='$WORKDIR'; SCALA_FILE='$SCALA_FILE'; RUNNER_FILE='$RUNNER_FILE'; BUILD_DIR='$BUILD_DIR'; OBJ_DIR='$OBJ_DIR'; run_inner"; then
  status="PASS"
  rc=0
else
  rc=$?
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: $TEST_NAME ... $status"
echo "HWE_BENCH_RESULTS_END"

if [ "$status" = "PASS" ]; then
  exit 0
fi

if [ "$rc" -eq 124 ]; then
  exit 124
fi

exit 1
