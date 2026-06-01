#!/bin/bash
set -euo pipefail

cd /home/xiangshan

TEST_NAME="loadunit_replay_from_fetch"
WORKDIR="/home/xiangshan/.hwe-loadunit-replay"
SCALA_FILE="/home/xiangshan/src/test/scala/xiangshan/mem/LoadUnitReplayFromFetchHarness.scala"
CPP_FILE="$WORKDIR/loadunit_replay_tb.cpp"
VERILOG_DIR="$WORKDIR/verilog"
LOCAL_VERILATOR="$WORKDIR/local-verilator"

mkdir -p "$WORKDIR" "$(dirname "$SCALA_FILE")"
rm -rf "$VERILOG_DIR" "$LOCAL_VERILATOR"

cat > "$SCALA_FILE" <<'EOF'
package xiangshan.mem

import chisel3._
import chisel3.stage.ChiselStage
import chipsalliance.rocketchip.config.Parameters
import top.MinimalConfig
import xiangshan._
import xiangshan.backend.fu.PMPRespBundle
import xiangshan.cache.DCacheWordResp
import xiangshan.cache.mmu.TlbResp

class LoadUnitReplayHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val issueLoad = Input(Bool())
    val tlbRespValid = Input(Bool())
    val tlbMiss = Input(Bool())
    val dcacheRespValid = Input(Bool())
    val dcacheMiss = Input(Bool())
    val dcacheReplay = Input(Bool())
    val matchInvalid = Input(Bool())
    val ldldViolation = Input(Bool())
    val ldldCheckEnable = Input(Bool())
    val s2LoadInValid = Output(Bool())
    val s3ReplayFromFetch = Output(Bool())
    val ldoutValid = Output(Bool())
  })

  val ldu = Module(new LoadUnit)

  val in = WireInit(0.U.asTypeOf(new ExuInput))
  in.uop.ctrl.fuType := FuType.ldu
  in.uop.ctrl.fuOpType := LSUOpType.ld
  in.uop.ctrl.rfWen := true.B
  in.uop.ctrl.fpWen := false.B
  in.uop.ctrl.flushPipe := false.B
  in.uop.ctrl.replayInst := false.B
  ldu.io.ldin.valid := io.issueLoad
  ldu.io.ldin.bits := in

  ldu.io.ldout.ready := true.B
  ldu.io.redirect.valid := false.B
  ldu.io.redirect.bits := 0.U.asTypeOf(new Redirect)
  ldu.io.rsIdx := 0.U
  ldu.io.isFirstIssue := true.B

  ldu.io.dcache.req.ready := true.B
  val dcacheResp = WireInit(0.U.asTypeOf(new DCacheWordResp))
  dcacheResp.miss := io.dcacheMiss
  dcacheResp.replay := io.dcacheReplay
  ldu.io.dcache.resp.valid := io.dcacheRespValid
  ldu.io.dcache.resp.bits := dcacheResp
  ldu.io.dcache.s1_disable_fast_wakeup := false.B
  ldu.io.dcache.s1_bank_conflict := false.B
  ldu.io.dcache.s2_hit := !io.dcacheMiss
  ldu.io.dcache.debug_s1_hit_way := 0.U

  ldu.io.sbuffer.forwardMaskFast := VecInit(Seq.fill(8)(false.B))
  ldu.io.sbuffer.forwardMask := VecInit(Seq.fill(8)(false.B))
  ldu.io.sbuffer.forwardData := VecInit(Seq.fill(8)(0.U(8.W)))
  ldu.io.sbuffer.dataInvalid := false.B
  ldu.io.sbuffer.matchInvalid := io.matchInvalid

  ldu.io.lsq.forward.forwardMaskFast := VecInit(Seq.fill(8)(false.B))
  ldu.io.lsq.forward.forwardMask := VecInit(Seq.fill(8)(false.B))
  ldu.io.lsq.forward.forwardData := VecInit(Seq.fill(8)(0.U(8.W)))
  ldu.io.lsq.forward.dataInvalidFast := false.B
  ldu.io.lsq.forward.dataInvalid := false.B
  ldu.io.lsq.forward.dataInvalidSqIdx := 0.U
  ldu.io.lsq.forward.matchInvalid := false.B

  ldu.io.lsq.loadViolationQuery.req.ready := true.B
  ldu.io.lsq.loadViolationQuery.resp.valid := io.ldldViolation
  val loadViolationResp = WireInit(0.U.asTypeOf(new LoadViolationQueryResp))
  loadViolationResp.have_violation := io.ldldViolation
  ldu.io.lsq.loadViolationQuery.resp.bits := loadViolationResp

  ldu.io.lsq.ldout.valid := false.B
  ldu.io.lsq.ldout.bits := 0.U.asTypeOf(new ExuOutput)
  ldu.io.lsq.trigger.lqLoadAddrTriggerHitVec := VecInit(Seq.fill(3)(false.B))

  ldu.io.trigger.foreach { trigger =>
    trigger.tdata2 := 0.U
    trigger.matchType := 0.U
    trigger.tEnable := false.B
  }

  ldu.io.tlb.req.ready := true.B
  val tlbResp = WireInit(0.U.asTypeOf(new TlbResp(2)))
  tlbResp.miss := io.tlbMiss
  tlbResp.fast_miss := io.tlbMiss
  tlbResp.static_pm.valid := false.B
  tlbResp.ptwBack := false.B
  ldu.io.tlb.resp.valid := io.tlbRespValid
  ldu.io.tlb.resp.bits := tlbResp

  ldu.io.pmp := 0.U.asTypeOf(new PMPRespBundle)

  ldu.io.fastpathIn.foreach(_ := 0.U.asTypeOf(new LoadToLoadIO))
  ldu.io.loadFastMatch := 0.U

  val csrCtrl = WireInit(0.U.asTypeOf(new CustomCSRCtrlIO))
  csrCtrl.ldld_vio_check_enable := io.ldldCheckEnable
  ldu.io.csrCtrl := csrCtrl

  io.s2LoadInValid := ldu.io.lsq.loadIn.valid
  io.s3ReplayFromFetch := ldu.io.lsq.s3_replay_from_fetch
  io.ldoutValid := ldu.io.ldout.valid
}

object LoadUnitReplayFromFetchEmit extends App {
  val targetDir = if (args.nonEmpty) args(0) else "build/loadunit-replay"
  val base = new MinimalConfig(1)
  implicit val p: Parameters = base.alterPartial {
    case XSCoreParamsKey => base(XSTileKey).head
  }
  (new ChiselStage).emitVerilog(new LoadUnitReplayHarness, Array("--target-dir", targetDir))
}
EOF

cat > "$CPP_FILE" <<'EOF'
#include "VLoadUnitReplayHarness.h"
#include "verilated.h"
#include <iostream>

static void tick(VLoadUnitReplayHarness* top) {
  top->clock = 0;
  top->eval();
  top->clock = 1;
  top->eval();
}

static void drive_defaults(VLoadUnitReplayHarness* top) {
  top->io_issueLoad = 0;
  top->io_tlbRespValid = 0;
  top->io_tlbMiss = 0;
  top->io_dcacheRespValid = 0;
  top->io_dcacheMiss = 0;
  top->io_dcacheReplay = 0;
  top->io_matchInvalid = 0;
  top->io_ldldViolation = 0;
  top->io_ldldCheckEnable = 0;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  auto* top = new VLoadUnitReplayHarness;

  top->reset = 1;
  drive_defaults(top);
  tick(top);
  tick(top);

  top->reset = 0;

  top->io_issueLoad = 1;
  tick(top);

  top->io_issueLoad = 0;
  top->io_tlbRespValid = 1;
  tick(top);

  top->io_tlbRespValid = 0;
  top->io_dcacheRespValid = 1;
  top->io_dcacheMiss = 1;
  top->io_matchInvalid = 1;
  top->eval();
  if (top->io_s2LoadInValid == 0) {
    std::cerr << "s2LoadInValid was low on the miss-path cycle" << std::endl;
    delete top;
    return 2;
  }
  tick(top);

  top->io_dcacheRespValid = 0;
  top->io_dcacheMiss = 0;
  top->io_matchInvalid = 0;
  top->eval();

  const bool pass = (top->io_ldoutValid == 0) && (top->io_s3ReplayFromFetch != 0);
  if (!pass) {
    std::cerr << "ldoutValid=" << static_cast<int>(top->io_ldoutValid)
              << " s3ReplayFromFetch=" << static_cast<int>(top->io_s3ReplayFromFetch)
              << std::endl;
  }

  delete top;
  return pass ? 0 : 1;
}
EOF

export MILL_VERSION="$(tr -d '\n' < .mill-version)"

run_case() {
  mill -i XiangShan.test.runMain xiangshan.mem.LoadUnitReplayFromFetchEmit "$VERILOG_DIR"

  mkdir -p "$LOCAL_VERILATOR/bin"
  ln -sf /tools/verilator-v4.210/bin/verilator "$LOCAL_VERILATOR/bin/verilator"
  ln -sf /tools/verilator-v4.210/bin/verilator_bin "$LOCAL_VERILATOR/bin/verilator_bin"
  ln -sf /tools/verilator-v4.210/share/verilator/bin/verilator_includer "$LOCAL_VERILATOR/bin/verilator_includer"
  ln -sfn /tools/verilator-v4.210/include "$LOCAL_VERILATOR/include"

  export VERILATOR_ROOT="$LOCAL_VERILATOR"
  export PATH="$VERILATOR_ROOT/bin:$PATH"

  verilator --cc "$VERILOG_DIR/LoadUnitReplayHarness.v" \
    --top-module LoadUnitReplayHarness \
    --exe "$CPP_FILE" \
    --Mdir "$VERILOG_DIR/obj_dir" \
    --build \
    -CFLAGS "-std=c++17" \
    -Wno-fatal \
    --x-initial 0 \
    --x-assign 0

  "$VERILOG_DIR/obj_dir/VLoadUnitReplayHarness"
}

status=0
result="PASS"
if ! run_case; then
  status=1
  result="FAIL"
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: $TEST_NAME ... $result"
echo "HWE_BENCH_RESULTS_END"
exit "$status"
