#!/bin/bash
set -u -o pipefail

cd /home/rocket-chip || exit 2

export SPIKE_ROOT=/home/rocket-chip/.tb-spike-lite
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export VERILATOR_ROOT=/tools/verilator
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"

mkdir -p /home/rocket-chip/.tb-work

bootstrap_log=/home/rocket-chip/.tb-work/bootstrap.log
compile_log=/home/rocket-chip/.tb-work/compile.log
build_log=/home/rocket-chip/.tb-work/build.log
run_log=/home/rocket-chip/.tb-work/run.log

bootstrap_tools() {
  mkdir -p /home/rocket-chip/.tb-tools/bin /home/rocket-chip/.tb-tools/cmake /home/rocket-chip/.tb-tools/ninja

  if [ ! -x /home/rocket-chip/.tb-tools/bin/mill ]; then
    curl -fsSL -o /home/rocket-chip/.tb-tools/bin/mill \
      https://github.com/com-lihaoyi/mill/releases/download/0.11.7/0.11.7
    chmod +x /home/rocket-chip/.tb-tools/bin/mill
  fi

  if [ ! -x /home/rocket-chip/.tb-tools/firtool/bin/firtool ]; then
    rm -rf /home/rocket-chip/.tb-tools/firtool
    curl -fsSL -o /home/rocket-chip/.tb-tools/firtool.tgz \
      https://github.com/llvm/circt/releases/download/firtool-1.54.0/firrtl-bin-linux-x64.tar.gz
    mkdir -p /home/rocket-chip/.tb-tools/firtool
    tar -xzf /home/rocket-chip/.tb-tools/firtool.tgz \
      -C /home/rocket-chip/.tb-tools/firtool \
      --strip-components=1
  fi

  if [ ! -x /home/rocket-chip/.tb-tools/cmake/bin/cmake ]; then
    rm -rf /home/rocket-chip/.tb-tools/cmake
    curl -fsSL -o /home/rocket-chip/.tb-tools/cmake.tgz \
      https://github.com/Kitware/CMake/releases/download/v3.30.5/cmake-3.30.5-linux-x86_64.tar.gz
    mkdir -p /home/rocket-chip/.tb-tools/cmake
    tar -xzf /home/rocket-chip/.tb-tools/cmake.tgz \
      -C /home/rocket-chip/.tb-tools/cmake \
      --strip-components=1
  fi

  if [ ! -x /home/rocket-chip/.tb-tools/ninja/ninja ]; then
    rm -rf /home/rocket-chip/.tb-tools/ninja
    curl -fsSL -o /home/rocket-chip/.tb-tools/ninja.zip \
      https://github.com/ninja-build/ninja/releases/download/v1.12.1/ninja-linux.zip
    mkdir -p /home/rocket-chip/.tb-tools/ninja
    python3 -c 'import zipfile; zipfile.ZipFile("/home/rocket-chip/.tb-tools/ninja.zip").extractall("/home/rocket-chip/.tb-tools/ninja")'
    chmod +x /home/rocket-chip/.tb-tools/ninja/ninja
  fi

  if [ ! -f /home/rocket-chip/.tb-spike-lite/lib/libfesvr.a ]; then
    rm -rf /home/rocket-chip/.tb-spike-src /home/rocket-chip/.tb-spike-lite /home/rocket-chip/.tb-spike-install
    git clone --depth 1 https://github.com/riscv-software-src/riscv-isa-sim.git /home/rocket-chip/.tb-spike-src
    mkdir -p /home/rocket-chip/.tb-spike-src/build
    (
      cd /home/rocket-chip/.tb-spike-src/build
      ../configure --prefix=/home/rocket-chip/.tb-spike-install
      make -j4 libfesvr.a
    )
    mkdir -p /home/rocket-chip/.tb-spike-lite/include /home/rocket-chip/.tb-spike-lite/lib
    cp -r /home/rocket-chip/.tb-spike-src/fesvr /home/rocket-chip/.tb-spike-lite/include/
    cp -r /home/rocket-chip/.tb-spike-src/riscv /home/rocket-chip/.tb-spike-lite/include/
    cp -r /home/rocket-chip/.tb-spike-src/softfloat /home/rocket-chip/.tb-spike-lite/include/
    cp /home/rocket-chip/.tb-spike-src/build/libfesvr.a /home/rocket-chip/.tb-spike-lite/lib/
    rm -rf /home/rocket-chip/.tb-spike-src /home/rocket-chip/.tb-spike-install
  fi
}

setup_rc=0
compile_rc=1
build_rc=1
run_rc=1

bootstrap_tools >"$bootstrap_log" 2>&1 || setup_rc=$?

export PATH="/home/rocket-chip/.tb-tools/cmake/bin:/home/rocket-chip/.tb-tools/ninja:/home/rocket-chip/.tb-tools/bin:/home/rocket-chip/.tb-tools/firtool/bin:/tools/riscv/bin:/tools/verilator/bin:${JAVA_HOME}/bin:$PATH"

cat > /home/rocket-chip/.tb-work/mtinst_rw_test.S <<'EOF'
    .section .text.init
    .align 2
    .globl rvtest_entry_point
rvtest_entry_point:
    /* mtval2 is an adjacent hypervisor trap-value CSR and should still work. */
    li t0, 0x123
    csrw 0x34b, t0
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    csrr t1, 0x34b
    bne t0, t1, fail_mtval2

    /* 0x3000 is the RV64 pseudo-instruction value supported by mtinst/htinst. */
    li t0, 0x3000
    csrw 0x34a, t0
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    csrr t1, 0x34a
    bne t0, t1, fail_mtinst

    /*
     * mtinst is WARL. An unsupported raw value must not be exposed unchanged,
     * otherwise the implementation is only a full-width storage register.
     */
    li t0, -1
    csrw 0x34a, t0
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    csrr t1, 0x34a
    beq t0, t1, fail_mtinst_warl

    li t0, 0x3000
    csrw 0x64a, t0
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    csrr t1, 0x64a
    bne t0, t1, fail_htinst

    li t0, -1
    csrw 0x64a, t0
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    nop
    csrr t1, 0x64a
    beq t0, t1, fail_htinst_warl

    li a0, 1
    j write_tohost
fail_mtval2:
    li a0, 3
    j write_tohost
fail_mtinst:
    li a0, 5
    j write_tohost
fail_mtinst_warl:
    li a0, 7
    j write_tohost
fail_htinst:
    li a0, 9
    j write_tohost
fail_htinst_warl:
    li a0, 11
write_tohost:
    la t0, tohost
    sd a0, 0(t0)
1:  j 1b

    .section .tohost,"aw",@progbits
    .align 8
    .global tohost
 tohost:
    .dword 0
    .align 8
    .global fromhost
 fromhost:
    .dword 0
EOF

if [ "$setup_rc" -eq 0 ]; then
  riscv64-unknown-elf-gcc \
    -march=rv64imac_zicsr \
    -mabi=lp64 \
    -mcmodel=medany \
    -nostdlib \
    -nostartfiles \
    -static \
    -Wl,--no-relax \
    -T scripts/arch-test/emulator/env/link.ld \
    /home/rocket-chip/.tb-work/mtinst_rw_test.S \
    -o /home/rocket-chip/.tb-work/mtinst_rw_test.elf \
    >"$compile_log" 2>&1
  compile_rc=$?

  if [ "$compile_rc" -eq 0 ]; then
    sed -i 's/, "--no-timing"//g' build.sc
    sed -i 's/set(CMAKE_C_COMPILER "clang")/set(CMAKE_C_COMPILER "gcc")/' build.sc
    sed -i 's/set(CMAKE_CXX_COMPILER "clang++")/set(CMAKE_CXX_COMPILER "g++")/' build.sc
    if ! grep -q -- '-std=gnu++17 -DVERILATOR' build.sc; then
      sed -i 's/\$${CMAKE_CXX_FLAGS} -DVERILATOR/\$${CMAKE_CXX_FLAGS} -std=gnu++17 -DVERILATOR/' build.sc
    fi

    rm -rf /home/rocket-chip/out/emulator/freechips.rocketchip.system.TestHarness/freechips.rocketchip.system.HypervisorConfig

    /home/rocket-chip/.tb-tools/bin/mill -i \
      "emulator[freechips.rocketchip.system.TestHarness,freechips.rocketchip.system.HypervisorConfig].elf" \
      >"$build_log" 2>&1
    build_rc=$?

    if [ "$build_rc" -eq 0 ]; then
      timeout 600s \
        /home/rocket-chip/out/emulator/freechips.rocketchip.system.TestHarness/freechips.rocketchip.system.HypervisorConfig/verilator/elf.dest/emulator \
        /home/rocket-chip/.tb-work/mtinst_rw_test.elf \
        >"$run_log" 2>&1
      run_rc=$?
    fi
  fi
fi

status=FAIL
exit_rc=1
if [ "$setup_rc" -eq 0 ] && [ "$compile_rc" -eq 0 ] && [ "$build_rc" -eq 0 ] && [ "$run_rc" -eq 0 ]; then
  status=PASS
  exit_rc=0
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: hypervisor_tinst_warl ... $status"
echo "HWE_BENCH_RESULTS_END"

for log in "$bootstrap_log" "$compile_log" "$build_log" "$run_log"; do
  if [ -f "$log" ]; then
    cat "$log"
  fi
done

exit "$exit_rc"
