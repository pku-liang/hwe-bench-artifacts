#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

MILL_BIN=/home/rocket-chip/.local/bin/mill
FIRTOOL_BIN=/home/rocket-chip/.local/tools/firtool-1.38.0/bin/firtool
LOCAL_VERILATOR_ROOT=/home/rocket-chip/.local/verilator-fixed
TEST_NAME=ptw_hypervisor_invalid_root_gpa
TEST_SCALA=/home/rocket-chip/src/main/scala/unittest/PR3600PTWHypervisorGFTest.scala
TEST_HARNESS_DIR=/home/rocket-chip/.pr3600-harness
ELAB_DIR=/home/rocket-chip/.pr3600-elab
VERILOG_DIR=/home/rocket-chip/.pr3600-verilog
OBJ_DIR=/home/rocket-chip/.pr3600-obj

export VERILATOR_ROOT="$LOCAL_VERILATOR_ROOT"
export PATH="$LOCAL_VERILATOR_ROOT/bin:$PATH"

write_test_sources() {
  mkdir -p "$TEST_HARNESS_DIR"

  cat > "$TEST_SCALA" <<'EOF'
package freechips.rocketchip.unittest

import chisel3._
import chisel3.experimental.UnlocatableSourceInfo
import org.chipsalliance.cde.config.{Config, Parameters}
import freechips.rocketchip.diplomacy.{AddressSet, RegionType, TransferSizes, ValName}
import freechips.rocketchip.rocket._
import freechips.rocketchip.subsystem.{BaseSubsystemConfig, CacheBlockBytes, SystemBusKey}
import freechips.rocketchip.tile._
import freechips.rocketchip.tilelink._

class PR3600PTWHypervisorGFTest(implicit val p: Parameters) extends UnitTest(timeout = 64) with HasNonDiplomaticTileParameters {
  private def zeroOf[T <: Data](x: T): T = 0.U.asTypeOf(chiselTypeOf(x))
  private val visiblePAddrBits = 32

  private val ptwVisibilitySource = TLClientNode(Seq(TLMasterPortParameters.v1(
    Seq(TLMasterParameters.v1(name = "pr3600-tile-visibility-source"))
  )))(ValName("pr3600_tile_visibility_source"))
  private val ptwVisibilityNode = TLEphemeralNode()(ValName("pr3600_tile_master"))
  private val ptwVisibilitySink = TLManagerNode(Seq(TLSlavePortParameters.v1(
    Seq(TLSlaveParameters.v1(
      address = Seq(AddressSet(0x0, (BigInt(1) << visiblePAddrBits) - 1)),
      regionType = RegionType.IDEMPOTENT,
      executable = true,
      supportsGet = TransferSizes(1, xLen / 8),
      supportsPutFull = TransferSizes(1, xLen / 8),
      supportsPutPartial = TransferSizes(1, xLen / 8),
    ).v2copy(name = Some("pr3600-tile-visibility-sink"))),
    beatBytes = xLen / 8,
    minLatency = 1,
  )))(ValName("pr3600_tile_visibility_sink"))
  ptwVisibilityNode := ptwVisibilitySource
  ptwVisibilitySink := ptwVisibilityNode

  private val ptwP = p.alterPartial { case TileVisibilityNodeKey => ptwVisibilityNode }

  private val edge: TLEdgeOut = new TLEdgeOut(
    TLMasterPortParameters.v1(Seq(TLMasterParameters.v1(name = "pr3600-ptw-test"))),
    TLSlavePortParameters.v1(
      Seq(TLSlaveParameters.v1(
        address = Seq(AddressSet(0x0, (BigInt(1) << visiblePAddrBits) - 1)),
        regionType = RegionType.IDEMPOTENT,
        executable = true,
        supportsGet = TransferSizes(1, xLen / 8),
        supportsPutFull = TransferSizes(1, xLen / 8),
        supportsPutPartial = TransferSizes(1, xLen / 8),
      ).v2copy(name = Some("pr3600-ptw-edge-manager"))),
      beatBytes = xLen / 8,
      minLatency = 1,
    ),
    ptwP,
    UnlocatableSourceInfo,
  )

  val ptw = Module(new PTW(1)(edge, ptwP))

  ptw.io.mem.req.ready := true.B
  ptw.io.mem.resp.valid := false.B
  ptw.io.mem.resp.bits := zeroOf(ptw.io.mem.resp.bits)
  ptw.io.mem.s2_nack := false.B
  ptw.io.mem.s2_nack_cause_raw := false.B
  ptw.io.mem.s2_uncached := false.B
  ptw.io.mem.s2_paddr := 0.U
  ptw.io.mem.replay_next := false.B
  ptw.io.mem.s2_xcpt := zeroOf(ptw.io.mem.s2_xcpt)
  ptw.io.mem.s2_gpa := 0.U
  ptw.io.mem.s2_gpa_is_pte := false.B
  ptw.io.mem.ordered := true.B
  ptw.io.mem.perf := zeroOf(ptw.io.mem.perf)
  ptw.io.mem.clock_enabled := true.B

  ptw.io.dpath.ptbr := zeroOf(ptw.io.dpath.ptbr)
  ptw.io.dpath.vsatp := zeroOf(ptw.io.dpath.vsatp)
  ptw.io.dpath.hgatp := zeroOf(ptw.io.dpath.hgatp)
  ptw.io.dpath.status := zeroOf(ptw.io.dpath.status)
  ptw.io.dpath.hstatus := zeroOf(ptw.io.dpath.hstatus)
  ptw.io.dpath.gstatus := zeroOf(ptw.io.dpath.gstatus)
  ptw.io.dpath.pmp := zeroOf(ptw.io.dpath.pmp)
  ptw.io.dpath.customCSRs.csrs.foreach { csr =>
    csr.ren := false.B
    csr.wen := false.B
    csr.wdata := 0.U
    csr.value := 0.U
  }
  ptw.io.dpath.sfence.valid := false.B
  ptw.io.dpath.sfence.bits := zeroOf(ptw.io.dpath.sfence.bits)

  val rootMode = (if (xLen == 32) 1 else pgLevels + 5).U
  val invalidRootPpn = (BigInt(1) << (pgLevels * pgLevelBits + maxHypervisorExtraAddrBits)).U(ptw.io.dpath.vsatp.ppn.getWidth.W)
  ptw.io.dpath.vsatp.mode := rootMode
  ptw.io.dpath.vsatp.ppn := invalidRootPpn
  ptw.io.dpath.hgatp.mode := rootMode
  ptw.io.dpath.hgatp.ppn := 0.U

  val issued = RegInit(false.B)
  val done = RegInit(false.B)
  val req = ptw.io.requestor(0).req
  val resp = ptw.io.requestor(0).resp

  ptw.io.requestor(0).customCSRs.csrs.foreach { csr =>
    csr.stall := false.B
    csr.set := false.B
    csr.sdata := 0.U
  }

  req.valid := io.start && !issued
  req.bits.valid := true.B
  req.bits.bits.addr := 0.U
  req.bits.bits.need_gpa := false.B
  req.bits.bits.vstage1 := true.B
  req.bits.bits.stage2 := true.B

  when (req.fire) {
    issued := true.B
  }

  when (resp.valid) {
    assert(resp.bits.gf, "PTW must raise a guest-page fault for an invalid stage-2 root GPA")
    done := resp.bits.gf
  }

  io.finished := done
}

class WithPR3600PTWHypervisorGFTest extends Config((site, here, up) => ({
  case TileKey =>
    RocketTileParams(
      core = RocketCoreParams(useHypervisor = true),
      dcache = Some(DCacheParams(
        rowBits = site(SystemBusKey).beatBits,
        nMSHRs = 0,
        blockBytes = site(CacheBlockBytes),
      )),
      icache = Some(ICacheParams(
        rowBits = site(SystemBusKey).beatBits,
        blockBytes = site(CacheBlockBytes),
      )),
    )
  case UnitTests => (q: Parameters) => {
    implicit val p = q
    Seq(Module(new PR3600PTWHypervisorGFTest))
  }
}))

class PR3600PTWHypervisorGFUnitTestConfig extends Config(
  new WithPR3600PTWHypervisorGFTest ++
  new BaseSubsystemConfig
)
EOF

  cat > "$TEST_HARNESS_DIR/harness.cpp" <<'EOF'
#include "VTestHarness.h"
#include "verilated.h"
#include <iostream>

static void tick(VTestHarness* top) {
  top->clock = 0;
  top->eval();
  top->clock = 1;
  top->eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  auto top = new VTestHarness;
  top->reset = 1;
  top->clock = 0;
  for (int i = 0; i < 5; ++i) tick(top);
  top->reset = 0;
  for (int cycle = 0; cycle < 200; ++cycle) {
    tick(top);
    if (top->io_success) {
      std::cout << "success" << std::endl;
      delete top;
      return 0;
    }
  }
  std::cerr << "timeout waiting for io_success" << std::endl;
  delete top;
  return 1;
}
EOF
}

run_test() {
  write_test_sources

  rm -rf "$ELAB_DIR" "$VERILOG_DIR" "$OBJ_DIR"
  mkdir -p "$ELAB_DIR" "$VERILOG_DIR" "$OBJ_DIR"

  "$MILL_BIN" -i "rocketchip[5.1.0].compile"
  "$MILL_BIN" -i "rocketchip[5.1.0].run" \
    --dir "$ELAB_DIR" \
    --top freechips.rocketchip.unittest.TestHarness \
    --config freechips.rocketchip.unittest.PR3600PTWHypervisorGFUnitTestConfig

  "$FIRTOOL_BIN" "$ELAB_DIR/TestHarness.fir" \
    --disable-annotation-unknown \
    -dedup \
    -O=debug \
    --split-verilog \
    --preserve-values=named \
    -o="$VERILOG_DIR"

  shopt -s nullglob
  local files=("$VERILOG_DIR"/*.sv "$TEST_HARNESS_DIR/harness.cpp")
  verilator --cc --exe --build \
    --top-module TestHarness \
    --Mdir "$OBJ_DIR" \
    -o pr3600_sim \
    -Wno-UNOPTTHREADS \
    -Wno-STMTDLY \
    -Wno-LATCH \
    -Wno-WIDTH \
    --x-assign unique \
    "${files[@]}"

  "$OBJ_DIR/pr3600_sim"
}

status=0

echo "HWE_BENCH_RESULTS_START"
if run_test; then
  echo "TEST: $TEST_NAME ... PASS"
else
  status=$?
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
