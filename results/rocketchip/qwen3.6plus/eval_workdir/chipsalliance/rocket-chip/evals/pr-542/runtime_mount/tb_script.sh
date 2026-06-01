#!/bin/bash
set -uo pipefail

cd /home/rocket-chip || exit 1

WORKDIR=/home/rocket-chip/.pr542
FESVR_PREFIX="$WORKDIR/fesvr-install"
EMU=/home/rocket-chip/emulator/emulator-rocketchip-DefaultConfig
TEST_SRC="$WORKDIR/pr542_mret_mpie.S"
TEST_ELF="$WORKDIR/pr542_mret_mpie.riscv"
TEST_LOG="$WORKDIR/pr542_mret_mpie.out"
JOBS=2
STATUS=FAIL
RC=1
SBT_CMD='java -Xmx2G -Xss8M -XX:MaxPermSize=256M -jar /home/rocket-chip/sbt-launch.jar'

export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$RISCV/bin:$PATH"
export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:+$JAVA_TOOL_OPTIONS }-XX:+IgnoreUnrecognizedVMOptions"

mkdir -p "$WORKDIR"
rm -f "$TEST_LOG"

if grep -q 'const string& name' csrc/verilator.h; then
  sed -i 's/const string& name/const std::string\& name/' csrc/verilator.h
fi

if [ ! -f "$FESVR_PREFIX/lib/libfesvr.so" ] && [ ! -f "$FESVR_PREFIX/lib/libfesvr.a" ]; then
  mkdir -p riscv-tools/riscv-fesvr/build
  (
    cd riscv-tools/riscv-fesvr/build
    ../configure --prefix="$FESVR_PREFIX"
    make -j"$JOBS"
    make install
  )
fi

if [ ! -f firrtl/utils/bin/firrtl.jar ]; then
  make -C firrtl -j"$JOBS" SBT="$SBT_CMD" root_dir=/home/rocket-chip/firrtl build-scala
fi

mkdir -p lib chisel3/lib
cp -p firrtl/utils/bin/firrtl.jar lib/
cp -p firrtl/utils/bin/firrtl.jar chisel3/lib/

cat > "$TEST_SRC" <<'EOF'
#include "riscv_test.h"
#include "test_macros.h"

RVTEST_RV64M
RVTEST_CODE_BEGIN

  li t0, MSTATUS_MIE
  csrs mstatus, t0

  ebreak

  TEST_CASE(2, a0, MSTATUS_MPIE,
    csrr a0, mstatus;
    li a1, MSTATUS_MPIE;
    and a0, a0, a1)

  TEST_PASSFAIL

mtvec_handler:
  csrr t0, mcause
  li t1, CAUSE_BREAKPOINT
  bne t0, t1, fail
  csrr t0, mepc
  addi t0, t0, 4
  csrw mepc, t0
  mret

RVTEST_CODE_END

  .data
RVTEST_DATA_BEGIN

  TEST_DATA

RVTEST_DATA_END
EOF

if riscv64-unknown-elf-gcc \
  -march=rv64g \
  -mabi=lp64 \
  -static \
  -mcmodel=medany \
  -fvisibility=hidden \
  -nostdlib \
  -nostartfiles \
  -I riscv-tools/riscv-tests/env/p \
  -I riscv-tools/riscv-tests/isa/macros/scalar \
  -T riscv-tools/riscv-tests/env/p/link.ld \
  "$TEST_SRC" \
  -o "$TEST_ELF" && \
  make -C emulator -j"$JOBS" \
    PROJECT=rocketchip \
    CONFIG=DefaultConfig \
    INSTALLED_VERILATOR="$VERILATOR_ROOT/bin/verilator" \
    CXXFLAGS="-O1 -I$FESVR_PREFIX/include -I/home/rocket-chip/riscv-tools/riscv-fesvr" \
    LDFLAGS="-L$FESVR_PREFIX/lib -Wl,-rpath,$FESVR_PREFIX/lib -lfesvr -lpthread" && \
  "$EMU" +max-cycles=200000 "$TEST_ELF" > "$TEST_LOG" 2>&1; then
  STATUS=PASS
  RC=0
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: mret_mpie_trap_return ... $STATUS"
echo "HWE_BENCH_RESULTS_END"

if [ -f "$TEST_LOG" ]; then
  cat "$TEST_LOG"
fi

exit "$RC"
