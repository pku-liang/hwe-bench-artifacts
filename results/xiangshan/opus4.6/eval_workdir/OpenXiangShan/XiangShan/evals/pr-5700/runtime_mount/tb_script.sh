#!/bin/bash
set -u -o pipefail

cd /home/xiangshan || exit 1

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-17-openjdk-amd64}"
VERILATOR_REAL_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export PATH="$JAVA_HOME/bin:$VERILATOR_REAL_ROOT/bin:/tools/riscv/bin:$PATH"

GEN_SCALA="/home/xiangshan/src/main/scala/xiangshan/mem/LoadUnitPr5700Gen.scala"
S1S0_CPP="/home/xiangshan/build/pr5700-s1s0_main.cpp"
S2_CPP="/home/xiangshan/build/pr5700-s2_main.cpp"
WRAP_ROOT="/home/xiangshan/verilator-toolroot"

write_sources() {
  mkdir -p /home/xiangshan/src/main/scala/xiangshan/mem
  mkdir -p /home/xiangshan/build

  cat > "$GEN_SCALA" <<'SCALA_EOF'
package xiangshan.mem

import chisel3._
import org.chipsalliance.cde.config.Parameters
import utility.{PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan._
import xiangshan.ExceptionNO._
import xiangshan.cache.mmu.Pbmt
import xiangshan.mem.LoadStage._

object Pr5700HarnessConfig {
  private val rootConfig = new top.TLConfig
  private val coreParams = rootConfig(XSTileKey).head
  private val backendParams = coreParams.backendParams

  backendParams.allExuParams.zipWithIndex.foreach { case (exuCfg, i) =>
    exuCfg.bindBackendParam(backendParams)
    exuCfg.updateIQWakeUpConfigs(backendParams.iqWakeUpParams)
    exuCfg.updateExuIdx(i)
  }
  backendParams.allSchdParams.foreach(_.bindBackendParam(backendParams))
  backendParams.allIssueParams.foreach { iqCfg =>
    iqCfg.bindBackendParam(backendParams)
    iqCfg.exuBlockParams.foreach(_.bindIssueBlockParam(iqCfg))
  }

  implicit val defaultConfig: Parameters = rootConfig.alterPartial {
    case XSCoreParamsKey => coreParams
  }.alter((site, here, up) => {
    case PerfCounterOptionsKey => PerfCounterOptions(false, false, XSPerfLevel.VERBOSE, 0)
  })
}

class Pr5700LoadUnitS1S0Harness(implicit override val p: Parameters) extends Module with HasMemBlockParameters {
  private val param = ldaParams.head
  param.bindBackendParam(backendParams)

  val io = IO(new Bundle {
    val inValid = Input(Bool())
    val outValid = Output(Bool())
    val outAlign = Output(Bool())
  })

  val s1 = Module(new LoadUnitS1(param))
  val s0 = Module(new LoadUnitS0(param))
  s0.io.unalignTail <> s1.io.unalignTail

  val inBits = WireDefault(0.U.asTypeOf(chiselTypeOf(s1.io_pipeIn.get.bits)))
  inBits.entrance := LoadEntrance.scalarIssue.U
  inBits.accessType.instrType := InstrType.scalar.U
  inBits.uop.fuOpType := LSUOpType.lw
  inBits.size := MemorySize.W.U
  inBits.mask := "hf".U
  inBits.vaddr := 15.U
  inBits.fullva := 15.U
  inBits.paddr.get := 15.U
  inBits.noQuery.get := true.B
  inBits.align.get := false.B
  inBits.unalignHead.get := true.B
  inBits.readWholeBank.get := false.B
  inBits.hasROBEntry := true.B
  s1.io_pipeIn.get.valid := io.inValid
  s1.io_pipeIn.get.bits := inBits
  s1.io_pipeOut.get.ready := true.B

  s1.io.redirect.valid := false.B
  s1.io.redirect.bits := 0.U.asTypeOf(chiselTypeOf(s1.io.redirect.bits))
  s1.io.kill := false.B
  s1.io.tlbResp.valid := false.B
  s1.io.tlbResp.bits := 0.U.asTypeOf(chiselTypeOf(s1.io.tlbResp.bits))
  s1.io.sqForwardResp.valid := false.B
  s1.io.sqForwardResp.bits := 0.U.asTypeOf(chiselTypeOf(s1.io.sqForwardResp.bits))
  s1.io.uncacheBypassResp.valid := false.B
  s1.io.uncacheBypassResp.bits := 0.U.asTypeOf(chiselTypeOf(s1.io.uncacheBypassResp.bits))
  s1.io.staNukeQueryReq.foreach { req =>
    req.valid := false.B
    req.bits := 0.U.asTypeOf(chiselTypeOf(req.bits))
  }
  s1.io.csrTrigger := 0.U.asTypeOf(chiselTypeOf(s1.io.csrTrigger))

  s0.io.replay.valid := false.B
  s0.io.replay.bits := 0.U.asTypeOf(chiselTypeOf(s0.io.replay.bits))
  s0.io.fastReplay.valid := false.B
  s0.io.fastReplay.bits := 0.U.asTypeOf(chiselTypeOf(s0.io.fastReplay.bits))
  s0.io.prefetchReq.valid := false.B
  s0.io.prefetchReq.bits := 0.U.asTypeOf(chiselTypeOf(s0.io.prefetchReq.bits))
  s0.io.vecldin.valid := false.B
  s0.io.vecldin.bits := 0.U.asTypeOf(chiselTypeOf(s0.io.vecldin.bits))
  s0.io.ldin.valid := false.B
  s0.io.ldin.bits := 0.U.asTypeOf(chiselTypeOf(s0.io.ldin.bits))

  s0.io.tlbReq.ready := true.B
  s0.io.dcacheReq.ready := true.B
  s0.io_pipeOut.get.ready := true.B

  io.outValid := s0.io_pipeOut.get.valid
  io.outAlign := s0.io_pipeOut.get.bits.align.get
}

class Pr5700LoadUnitS2Harness(implicit override val p: Parameters) extends Module with HasMemBlockParameters {
  private val param = ldaParams.head
  param.bindBackendParam(backendParams)

  val io = IO(new Bundle {
    val inValid = Input(Bool())
    val align = Input(Bool())
    val pbmt = Input(UInt(Pbmt.width.W))
    val outValid = Output(Bool())
    val loadAddrMisaligned = Output(Bool())
    val loadAccessFault = Output(Bool())
  })

  val stage = Module(new LoadUnitS2(param))

  val inBits = WireDefault(0.U.asTypeOf(chiselTypeOf(stage.io_pipeIn.get.bits)))
  inBits.entrance := LoadEntrance.scalarIssue.U
  inBits.accessType.instrType := InstrType.scalar.U
  inBits.align.get := io.align
  inBits.unalignHead.get := false.B
  inBits.readWholeBank.get := false.B
  inBits.tlbAccessResult.get := TlbAccessResult.hit.U
  inBits.pbmt.get := io.pbmt
  inBits.mask := "hf".U
  inBits.vaddr := 1.U
  inBits.fullva := 1.U
  inBits.paddr.get := 1.U
  inBits.hasROBEntry := true.B
  inBits.shouldFastReplay.get := false.B
  stage.io_pipeIn.get.valid := io.inValid
  stage.io_pipeIn.get.bits := inBits
  stage.io_pipeOut.get.ready := true.B

  stage.io.redirect.valid := false.B
  stage.io.redirect.bits := 0.U.asTypeOf(chiselTypeOf(stage.io.redirect.bits))
  stage.io.kill := false.B
  stage.io.pmp := 0.U.asTypeOf(chiselTypeOf(stage.io.pmp))
  stage.io.tlbHint := 0.U.asTypeOf(chiselTypeOf(stage.io.tlbHint))
  stage.io.dcacheBankConflict := false.B
  stage.io.dcacheMSHRNack := false.B
  stage.io.dcacheResp.valid := false.B
  stage.io.dcacheResp.bits := 0.U.asTypeOf(chiselTypeOf(stage.io.dcacheResp.bits))
  stage.io.sqForwardResp.valid := false.B
  stage.io.sqForwardResp.bits := 0.U.asTypeOf(chiselTypeOf(stage.io.sqForwardResp.bits))
  stage.io.sbufferForwardResp.valid := false.B
  stage.io.sbufferForwardResp.bits := 0.U.asTypeOf(chiselTypeOf(stage.io.sbufferForwardResp.bits))
  stage.io.uncacheForwardResp.valid := false.B
  stage.io.uncacheForwardResp.bits := 0.U.asTypeOf(chiselTypeOf(stage.io.uncacheForwardResp.bits))
  stage.io.mshrForwardResp.valid := false.B
  stage.io.mshrForwardResp.bits := 0.U.asTypeOf(chiselTypeOf(stage.io.mshrForwardResp.bits))
  stage.io.tldForwardResp.valid := false.B
  stage.io.tldForwardResp.bits := 0.U.asTypeOf(chiselTypeOf(stage.io.tldForwardResp.bits))
  stage.io.uncacheBypassResp.valid := false.B
  stage.io.uncacheBypassResp.bits := 0.U.asTypeOf(chiselTypeOf(stage.io.uncacheBypassResp.bits))
  stage.io.staNukeQueryReq.foreach { req =>
    req.valid := false.B
    req.bits := 0.U.asTypeOf(chiselTypeOf(req.bits))
  }
  stage.io.rarNukeQueryReq.ready := true.B
  stage.io.rawNukeQueryReq.ready := true.B
  stage.io.csrCtrl := 0.U.asTypeOf(chiselTypeOf(stage.io.csrCtrl))

  io.outValid := stage.io_pipeOut.get.valid
  io.loadAddrMisaligned := stage.io_pipeOut.get.bits.uop.exceptionVec(loadAddrMisaligned)
  io.loadAccessFault := stage.io_pipeOut.get.bits.uop.exceptionVec(loadAccessFault)
}

object Pr5700LoadUnitS1S0Main extends App {
  import Pr5700HarnessConfig.defaultConfig
  circt.stage.ChiselStage.emitSystemVerilogFile(
    new Pr5700LoadUnitS1S0Harness()(defaultConfig),
    Array("--target-dir", "build/pr5700-s1s0"),
    Array("--split-verilog")
  )
}

object Pr5700LoadUnitS2Main extends App {
  import Pr5700HarnessConfig.defaultConfig
  circt.stage.ChiselStage.emitSystemVerilogFile(
    new Pr5700LoadUnitS2Harness()(defaultConfig),
    Array("--target-dir", "build/pr5700-s2"),
    Array("--split-verilog")
  )
}
SCALA_EOF

  cat > "$S1S0_CPP" <<'CPP_EOF'
#include <iostream>
#include <verilated.h>
#include "VPr5700LoadUnitS1S0Harness.h"

static void tick(VPr5700LoadUnitS1S0Harness* top) {
  top->clock = 0;
  top->eval();
  top->clock = 1;
  top->eval();
  top->clock = 0;
  top->eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  auto* top = new VPr5700LoadUnitS1S0Harness;
  top->reset = 1;
  top->io_inValid = 0;
  tick(top);

  top->reset = 0;
  top->io_inValid = 1;
  tick(top);

  const bool pass = top->io_outValid && !top->io_outAlign;
  std::cout << "s1->s0 outValid=" << int(top->io_outValid)
            << " outAlign=" << int(top->io_outAlign) << std::endl;
  delete top;
  return pass ? 0 : 1;
}
CPP_EOF

  cat > "$S2_CPP" <<'CPP_EOF'
#include <iostream>
#include <verilated.h>
#include "VPr5700LoadUnitS2Harness.h"

static void tick(VPr5700LoadUnitS2Harness* top) {
  top->clock = 0;
  top->eval();
  top->clock = 1;
  top->eval();
  top->clock = 0;
  top->eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  auto* top = new VPr5700LoadUnitS2Harness;
  top->reset = 1;
  top->io_inValid = 0;
  top->io_align = 0;
  top->io_pbmt = 0;
  tick(top);

  top->reset = 0;
  top->io_inValid = 1;
  top->io_align = 0;

  top->io_pbmt = 2;
  tick(top);
  const bool mmio_pass = top->io_outValid && top->io_loadAccessFault && !top->io_loadAddrMisaligned;
  std::cout << "s2 mmio outValid=" << int(top->io_outValid)
            << " AF=" << int(top->io_loadAccessFault)
            << " AM=" << int(top->io_loadAddrMisaligned) << std::endl;

  top->io_pbmt = 1;
  tick(top);
  const bool nc_pass = top->io_outValid && !top->io_loadAccessFault && top->io_loadAddrMisaligned;
  std::cout << "s2 nc outValid=" << int(top->io_outValid)
            << " AF=" << int(top->io_loadAccessFault)
            << " AM=" << int(top->io_loadAddrMisaligned) << std::endl;

  delete top;
  return (mmio_pass && nc_pass) ? 0 : 1;
}
CPP_EOF
}

prepare_verilator_root() {
  local verilator_root="$VERILATOR_REAL_ROOT"
  mkdir -p "$WRAP_ROOT/bin"
  ln -sfn "$verilator_root/share/verilator/include" "$WRAP_ROOT/include"
  ln -sfn "$verilator_root/share/verilator/bin/verilator_includer" "$WRAP_ROOT/bin/verilator_includer"
  ln -sfn "$verilator_root/share/verilator/bin/verilator_ccache_report" "$WRAP_ROOT/bin/verilator_ccache_report"

  cat > "$WRAP_ROOT/bin/verilator_bin" <<'SH_EOF'
#!/bin/bash
set -euo pipefail
args=()
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-j" ] && [ "$#" -ge 2 ] && [ "$2" = "0" ]; then
    args+=("-j" "1")
    shift 2
  else
    args+=("$1")
    shift
  fi
done
exec "${VERILATOR_REAL_ROOT:-/tools/verilator}/bin/verilator_bin" "${args[@]}"
SH_EOF
  chmod +x "$WRAP_ROOT/bin/verilator_bin"
}

collect_sv_files() {
  local dir="$1"
  find "$dir" -type f -name '*.sv' | sort
}

emit_wrappers() {
  rm -rf /home/xiangshan/build/pr5700-s1s0 /home/xiangshan/build/pr5700-s2
  mkdir -p /home/xiangshan/build/pr5700-s1s0 /home/xiangshan/build/pr5700-s2

  mill --no-server -Djvm-xmx=8G -Djvm-xss=256m \
    xiangshan.runMain xiangshan.mem.Pr5700LoadUnitS1S0Main \
    > /home/xiangshan/pr5700_emit_s1s0.log 2>&1 || return 1

  mill --no-server -Djvm-xmx=8G -Djvm-xss=256m \
    xiangshan.runMain xiangshan.mem.Pr5700LoadUnitS2Main \
    > /home/xiangshan/pr5700_emit_s2.log 2>&1 || return 1

  return 0
}

run_s1s0() {
  local src_dir="/home/xiangshan/build/pr5700-s1s0"
  local -a sv_files=()
  local -a inc_flags=("-I$src_dir")
  [ -d "$src_dir/verification" ] && inc_flags+=("-I$src_dir/verification")
  mapfile -t sv_files < <(collect_sv_files "$src_dir")

  if [ "${#sv_files[@]}" -eq 0 ]; then
    echo "[ERROR] No generated SystemVerilog found under $src_dir" > /home/xiangshan/pr5700_vlt_gen_s1s0.log
    return 1
  fi

  rm -rf /home/xiangshan/build/pr5700-s1s0_obj
  verilator -Wno-LATCH -Wno-UNOPTFLAT --cc --exe -j 1 \
    -CFLAGS -std=c++17 \
    --top-module Pr5700LoadUnitS1S0Harness \
    "${inc_flags[@]}" \
    "${sv_files[@]}" \
    "$S1S0_CPP" \
    -Mdir /home/xiangshan/build/pr5700-s1s0_obj \
    > /home/xiangshan/pr5700_vlt_gen_s1s0.log 2>&1 || return 1

  make -C /home/xiangshan/build/pr5700-s1s0_obj \
    -f VPr5700LoadUnitS1S0Harness.mk \
    VERILATOR_ROOT="$WRAP_ROOT" \
    -j 1 \
    > /home/xiangshan/pr5700_vlt_make_s1s0.log 2>&1 || return 1

  /home/xiangshan/build/pr5700-s1s0_obj/VPr5700LoadUnitS1S0Harness \
    > /home/xiangshan/pr5700_run_s1s0.log 2>&1
}

run_s2() {
  local src_dir="/home/xiangshan/build/pr5700-s2"
  local -a sv_files=()
  local -a inc_flags=("-I$src_dir")
  [ -d "$src_dir/verification" ] && inc_flags+=("-I$src_dir/verification")
  mapfile -t sv_files < <(collect_sv_files "$src_dir")

  if [ "${#sv_files[@]}" -eq 0 ]; then
    echo "[ERROR] No generated SystemVerilog found under $src_dir" > /home/xiangshan/pr5700_vlt_gen_s2.log
    return 1
  fi

  rm -rf /home/xiangshan/build/pr5700-s2_obj
  verilator -Wno-LATCH -Wno-UNOPTFLAT --cc --exe -j 1 \
    -CFLAGS -std=c++17 \
    --top-module Pr5700LoadUnitS2Harness \
    "${inc_flags[@]}" \
    "${sv_files[@]}" \
    "$S2_CPP" \
    -Mdir /home/xiangshan/build/pr5700-s2_obj \
    > /home/xiangshan/pr5700_vlt_gen_s2.log 2>&1 || return 1

  make -C /home/xiangshan/build/pr5700-s2_obj \
    -f VPr5700LoadUnitS2Harness.mk \
    VERILATOR_ROOT="$WRAP_ROOT" \
    -j 1 \
    > /home/xiangshan/pr5700_vlt_make_s2.log 2>&1 || return 1

  /home/xiangshan/build/pr5700-s2_obj/VPr5700LoadUnitS2Harness \
    > /home/xiangshan/pr5700_run_s2.log 2>&1
}

show_log_tail() {
  local file="$1"
  if [ -f "$file" ]; then
    echo "----- $(basename "$file") -----"
    tail -n 40 "$file"
  fi
}

write_sources
prepare_verilator_root

s1s0_rc=1
s2_rc=1

if emit_wrappers; then
  run_s1s0
  s1s0_rc=$?
  run_s2
  s2_rc=$?
fi

echo "HWE_BENCH_RESULTS_START"
if [ "$s1s0_rc" -eq 0 ]; then
  echo "TEST: loadunit_s0_unalign_tail ... PASS"
else
  echo "TEST: loadunit_s0_unalign_tail ... FAIL"
fi
if [ "$s2_rc" -eq 0 ]; then
  echo "TEST: loadunit_s2_mmio_exception ... PASS"
else
  echo "TEST: loadunit_s2_mmio_exception ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ "$s1s0_rc" -eq 0 ] && [ "$s2_rc" -eq 0 ]; then
  exit 0
fi

show_log_tail /home/xiangshan/pr5700_emit_s1s0.log
show_log_tail /home/xiangshan/pr5700_emit_s2.log
show_log_tail /home/xiangshan/pr5700_vlt_gen_s1s0.log
show_log_tail /home/xiangshan/pr5700_vlt_make_s1s0.log
show_log_tail /home/xiangshan/pr5700_run_s1s0.log
show_log_tail /home/xiangshan/pr5700_vlt_gen_s2.log
show_log_tail /home/xiangshan/pr5700_vlt_make_s2.log
show_log_tail /home/xiangshan/pr5700_run_s2.log
exit 1
