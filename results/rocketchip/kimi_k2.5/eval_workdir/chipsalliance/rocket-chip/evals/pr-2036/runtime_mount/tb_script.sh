#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export NUM_JOBS="${NUM_JOBS:-4}"
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export JAVA_HOME=/opt/jdk8
export PATH="${JAVA_HOME}/bin:/tools/riscv/bin:/tools/verilator/bin:${PATH}"
export LD_LIBRARY_PATH="/home/rocket-chip/.deps/riscv-fesvr/build${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"

WORKDIR=/home/rocket-chip/.hwe-bench/pr2036
mkdir -p "${WORKDIR}"

sanitize_sbt_builds() {
  printf '%s\n' \
    'addSbtPlugin("org.xerial.sbt" % "sbt-pack" % "0.9.3")' \
    'addSbtPlugin("com.eed3si9n" % "sbt-buildinfo" % "0.7.0")' \
    > /home/rocket-chip/project/plugins.sbt

  printf '%s\n' \
    'resolvers += Classpaths.sbtPluginReleases' \
    '' \
    'addSbtPlugin("com.eed3si9n" % "sbt-buildinfo" % "0.7.0")' \
    > /home/rocket-chip/chisel3/project/plugins.sbt

  grep -v '^enablePlugins(SiteScaladocPlugin)' /home/rocket-chip/chisel3/build.sbt \
    | grep -v '^  (scalastyleConfig in Test)' \
    | grep -v '^  enablePlugins(ScalaUnidocPlugin)\.' \
    > /home/rocket-chip/chisel3/build.sbt.tmp
  mv /home/rocket-chip/chisel3/build.sbt.tmp /home/rocket-chip/chisel3/build.sbt

  printf '%s\n' \
    'resolvers += Classpaths.sbtPluginReleases' \
    '' \
    'addSbtPlugin("com.eed3si9n" % "sbt-assembly" % "0.14.6")' \
    'addSbtPlugin("com.simplytyped" % "sbt-antlr4" % "0.8.1")' \
    'addSbtPlugin("com.github.gseitz" % "sbt-protobuf" % "0.6.3")' \
    '' \
    'libraryDependencies += "com.github.os72" % "protoc-jar" % "3.5.1.1"' \
    > /home/rocket-chip/firrtl/project/plugins.sbt

  awk '/^\/\/ ScalaDoc$/ { skip=1; next } skip && /^fork := true$/ { skip=0 } !skip { print }' \
    /home/rocket-chip/firrtl/build.sbt \
    | grep -v '^enablePlugins(SiteScaladocPlugin)' \
    | grep -v '^enablePlugins(ScalaUnidocPlugin)' \
    > /home/rocket-chip/firrtl/build.sbt.tmp
  mv /home/rocket-chip/firrtl/build.sbt.tmp /home/rocket-chip/firrtl/build.sbt
}

write_testcase() {
  cat > "${WORKDIR}/mret_regression.S" <<'EOF'
    .section .text.init
    .globl _start
_start:
    la t0, trap_handler
    csrw mtvec, t0
    la t0, trap_count
    sw zero, 0(t0)
    ecall

after_trap:
    la t0, tohost
    li t1, 1
    sd t1, 0(t0)
1:  j 1b

trap_handler:
    la t0, trap_count
    lw t1, 0(t0)
    bnez t1, fail
    addi t1, t1, 1
    sw t1, 0(t0)
    csrr t2, mepc
    addi t2, t2, 4
    csrw mepc, t2
    addi zero, zero, 1024
    nop
    nop
    mret

fail:
    la t0, tohost
    li t1, 3
    sd t1, 0(t0)
2:  j 2b

    .section .bss
    .align 3
trap_count:
    .word 0

    .section .tohost,"aw",@progbits
    .align 6
    .globl tohost
    .globl fromhost
tohost:
    .dword 0
fromhost:
    .dword 0
EOF

  cat > "${WORKDIR}/mret_regression.ld" <<'EOF'
OUTPUT_ARCH(riscv)
ENTRY(_start)
SECTIONS
{
  . = 0x80000000;
  .text.init : { *(.text.init) }
  .text : { *(.text*) }
  .rodata : { *(.rodata*) }
  .data : { *(.data*) }
  .bss : {
    *(.bss*)
    *(COMMON)
  }
  . = ALIGN(64);
  .tohost : { *(.tohost) }
}
EOF

  riscv64-unknown-elf-gcc \
    -nostdlib \
    -nostartfiles \
    -static \
    -march=rv64imac_zicsr \
    -mabi=lp64 \
    -T "${WORKDIR}/mret_regression.ld" \
    -o "${WORKDIR}/mret_regression.riscv" \
    "${WORKDIR}/mret_regression.S"
}

build_and_run() {
  timeout 1100 make -C emulator -j"${NUM_JOBS}" \
    CONFIG=DefaultConfig \
    INSTALLED_VERILATOR=/tools/verilator/bin/verilator \
    VERILATOR="/tools/verilator/bin/verilator --cc --exe -Wno-LATCH" \
    CXXFLAGS="-I/home/rocket-chip/.deps/riscv-fesvr" \
    LDFLAGS="-L/home/rocket-chip/.deps/riscv-fesvr/build -lfesvr -lpthread"

  timeout 120 ./emulator/emulator-freechips.rocketchip.system-DefaultConfig \
    +cycle-count \
    +max-cycles=50000 \
    "${WORKDIR}/mret_regression.riscv"
}

rc=0
status=PASS
if sanitize_sbt_builds && write_testcase && build_and_run; then
  status=PASS
  rc=0
else
  rc=$?
  status=FAIL
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: mret_not_misdetected_as_dret ... ${status}"
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
