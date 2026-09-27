#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export VERILATOR_ROOT=/tools/verilator
export RISCV_HOME=/tools/riscv
export MILL_VERSION=0.9.8
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/mill/bin:$PATH"

TEST_NAME="memblock_atomic_exception_hold"
ELAB_LOG=/home/xiangshan/tbgen_elab.log
VERI_LOG=/home/xiangshan/tbgen_veri.log
RUN_LOG=/home/xiangshan/tbgen_run.log

show_log_tail() {
  local label="$1"
  local file="$2"
  if [ -f "$file" ]; then
    echo "---- $label (tail) ----"
    tail -n 80 "$file"
  fi
}

mkdir -p src/test/scala/tbgen

cat > src/test/scala/tbgen/MemBlockGen.scala <<'EOT'
package tbgen

import chisel3._
import chisel3.stage.ChiselGeneratorAnnotation
import chipsalliance.rocketchip.config.Parameters
import freechips.rocketchip.diplomacy.{AddressSet, LazyModule, LazyModuleImp}
import freechips.rocketchip.tilelink.{TLBuffer, TLCacheCork, TLRAM}
import top.{ArgParser, XiangShanStage}
import xiangshan.{XSCoreParamsKey, XSTileKey}
import xiangshan.backend.MemBlock

class BoundMemBlockHarness(implicit p: Parameters) extends LazyModule {
  val mem = LazyModule(new MemBlock)
  val cacheRam = LazyModule(new TLRAM(AddressSet(0x00000000L, 0x0fffffffL), beatBytes = 32))
  val mmioRam = LazyModule(new TLRAM(AddressSet(0x10000000L, 0x0fffffffL), cacheable = false, beatBytes = 32))

  cacheRam.node := TLCacheCork() := TLBuffer() := mem.dcache.clientNode
  mmioRam.node := TLBuffer() := mem.uncache.clientNode

  lazy val module = new LazyModuleImp(this) {
    val io = IO(chiselTypeOf(mem.module.io))
    io <> mem.module.io
  }
}

object MemBlockGen extends App {
  val (baseConfig, firrtlOpts) = ArgParser.parse(args)
  val coreParams = baseConfig(XSTileKey).head
  val config = baseConfig.alterPartial {
    case XSCoreParamsKey => coreParams
  }

  XiangShanStage.execute(
    firrtlOpts,
    Seq(
      ChiselGeneratorAnnotation(() => {
        implicit val p: Parameters = config
        LazyModule(new BoundMemBlockHarness).module
      })
    )
  )
}
EOT

cat > /home/xiangshan/tbgen_memblock_check.cpp <<'EOT'
#include "VBoundMemBlockHarness.h"
#include "VBoundMemBlockHarness___024root.h"
#include "verilated.h"
#include <cstdint>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>

static void tick(VBoundMemBlockHarness& top) {
  top.clock = 0;
  top.eval();
  top.clock = 1;
  top.eval();
  top.clock = 0;
  top.eval();
}

static std::string hex_value(uint64_t value) {
  std::ostringstream os;
  os << "0x" << std::hex << value;
  return os.str();
}

static bool expect_equal(const char* phase, int cycle, uint64_t seen, uint64_t expected) {
  if (seen == expected) return true;
  std::cerr << phase << " cycle=" << cycle << " expected=" << hex_value(expected)
            << " seen=" << hex_value(seen) << std::endl;
  return false;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Verilated::randReset(0);

  VBoundMemBlockHarness top;
  auto* root = top.rootp;
  const uint64_t kAddr = 0x123456789ULL;

  top.clock = 0;
  top.reset = 1;
  top.io_hartId = 0;
  top.io_redirect_valid = 0;
  top.io_lsqio_exceptionAddr_isStore = 0;
  for (int i = 0; i < 2; ++i) tick(top);
  top.reset = 0;
  top.eval();

  if (top.io_lsqio_exceptionAddr_vaddr == kAddr) {
    std::cerr << "unexpected initial LSQ exception address collision" << std::endl;
    return 10;
  }

  root->BoundMemBlockHarness__DOT__mem__DOT__atomicsExceptionAddress = kAddr;
  root->BoundMemBlockHarness__DOT__mem__DOT__atomicsUnit__DOT__in_src_0 = kAddr;
  root->BoundMemBlockHarness__DOT__mem__DOT__atomicsUnit__DOT__atom_override_xtval = 1;
  top.eval();

  tick(top);

  for (int cycle = 0; cycle < 3; ++cycle) {
    tick(top);
    if (!expect_equal("pre_redirect", cycle, top.io_lsqio_exceptionAddr_vaddr, kAddr)) {
      return 1;
    }
  }

  top.io_redirect_valid = 1;
  tick(top);
  top.io_redirect_valid = 0;

  for (int cycle = 0; cycle < 9; ++cycle) {
    tick(top);
    if (!expect_equal("post_redirect_hold", cycle, top.io_lsqio_exceptionAddr_vaddr, kAddr)) {
      return 2;
    }
  }

  int drop_cycle = -1;
  for (int cycle = 9; cycle < 14; ++cycle) {
    tick(top);
    const uint64_t seen = top.io_lsqio_exceptionAddr_vaddr;
    if (drop_cycle < 0) {
      if (seen != kAddr) {
        drop_cycle = cycle;
      }
    } else if (seen == kAddr) {
      std::cerr << "address reappeared after clear at cycle=" << cycle
                << " seen=" << hex_value(seen) << std::endl;
      return 3;
    }
  }

  if (drop_cycle < 0) {
    std::cerr << "address did not clear after delayed redirect window" << std::endl;
    return 4;
  }

  std::cout << "property holds; drop_cycle=" << drop_cycle << std::endl;
  return 0;
}
EOT

cat > /home/xiangshan/tbgen_memblock_dpi_stub.cpp <<'EOT'
#include <svdpi.h>
extern "C" void v_difftest_LrScEvent(char, svBit, svBit) {}
EOT

rm -rf build/tbgen-memblock obj_dir_run

echo "HWE_BENCH_RESULTS_START"

set +e
mill -i XiangShan.test.runMain tbgen.MemBlockGen \
  -td build/tbgen-memblock \
  --config MinimalConfig \
  --output-file BoundMemBlockHarness.sv \
  --infer-rw \
  --full-stacktrace \
  > "$ELAB_LOG" 2>&1
elab_status=$?

veri_status=1
run_status=1
if [ "$elab_status" -eq 0 ]; then
  verilator -cc build/tbgen-memblock/BoundMemBlockHarness.sv.v \
    build/tbgen-memblock/DifftestLrScEvent.v \
    build/tbgen-memblock/plusarg_reader.v \
    --top-module BoundMemBlockHarness \
    --Mdir obj_dir_run \
    --exe /home/xiangshan/tbgen_memblock_check.cpp /home/xiangshan/tbgen_memblock_dpi_stub.cpp \
    --build -j 4 \
    -Wno-fatal \
    -CFLAGS "-O0" \
    -LDFLAGS "-O0" \
    > "$VERI_LOG" 2>&1
  veri_status=$?
fi

if [ "$elab_status" -eq 0 ] && [ "$veri_status" -eq 0 ]; then
  ./obj_dir_run/VBoundMemBlockHarness > "$RUN_LOG" 2>&1
  run_status=$?
fi
set -e

if [ "$elab_status" -eq 0 ] && [ "$veri_status" -eq 0 ] && [ "$run_status" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "elab_status=$elab_status veri_status=$veri_status run_status=$run_status"
show_log_tail "tbgen elaboration log" "$ELAB_LOG"
show_log_tail "verilator build log" "$VERI_LOG"
show_log_tail "simulation log" "$RUN_LOG"
echo "TEST: $TEST_NAME ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
