#!/bin/bash
set -u

cd /home/cva6 || exit 1

if [ -f /etc/cva6_tools_path.sh ]; then
  # Reuse the toolchain selected during prepare if the environment provides it.
  source /etc/cva6_tools_path.sh
fi

TEST_NAME="cvxif_invalid_funct7_mask"
TB_DIR="/home/cva6/.tb_cvxif_decoder"
PROBE_S="$TB_DIR/${TEST_NAME}.S"
ELF="$TB_DIR/${TEST_NAME}.elf"
RISCV_GCC_BIN="${RISCV:-/tools/riscv}/bin/riscv-none-elf-gcc"
SPIKE_SRC_DIR="/home/cva6/vendor/riscv/riscv-isa-sim"
SPIKE_PREFIX="/home/cva6/tools/spike"
SPIKE_BIN="$SPIKE_PREFIX/bin/spike"

mkdir -p "$TB_DIR"

cat > "$PROBE_S" <<'EOF'
#include "encoding.h"

  .section .bss
  .align 2
illegal_seen:
  .word 0
unexpected_trap:
  .word 0

  .section .text
  .globl main
main:
  li a1, 5
  li a2, 7
  # funct7=0x18 aliases CUS_ADD_MULTI only if funct7[6:4] are ignored.
  .word 0x30c586fb

  la t0, unexpected_trap
  lw t1, 0(t0)
  bnez t1, fail_unexpected

  la t0, illegal_seen
  lw t1, 0(t0)
  beqz t1, fail_not_illegal

  li a0, 0
  call exit

fail_not_illegal:
  li a0, 1
  call exit

fail_unexpected:
  li a0, 2
  call exit

  .globl handle_trap
handle_trap:
  li t0, CAUSE_ILLEGAL_INSTRUCTION
  bne a0, t0, handle_unexpected

  la t1, illegal_seen
  li t2, 1
  sw t2, 0(t1)
  addi a0, a1, 4
  ret

handle_unexpected:
  la t1, unexpected_trap
  li t2, 1
  sw t2, 0(t1)
  addi a0, a1, 4
  ret
EOF

set +e

"$RISCV_GCC_BIN" \
  -march=rv32imc_zicsr \
  -mabi=ilp32 \
  -static \
  -mcmodel=medany \
  -fvisibility=hidden \
  -DNOPRINT=1 \
  -nostdlib \
  -nostartfiles \
  "$PROBE_S" \
  verif/tests/custom/common/syscalls.c \
  verif/tests/custom/common/crt.S \
  -Iverif/tests/custom/env \
  -Iverif/tests/custom/common \
  -T verif/tests/custom/common/test.ld \
  -lgcc \
  -o "$ELF"
gcc_rc=$?

build_rc=0
run_rc=0

if [ "$gcc_rc" -eq 0 ]; then
  rm -rf "$SPIKE_SRC_DIR/build" "$SPIKE_PREFIX"
  (
    export ROOT_PROJECT=/home/cva6
    export SPIKE_SRC_DIR="$SPIKE_SRC_DIR"
    export SPIKE_INSTALL_DIR="$SPIKE_PREFIX"
    export NUM_JOBS="${NUM_JOBS:-4}"
    bash verif/regress/install-spike.sh
  )
  build_rc=$?
fi

if [ "$gcc_rc" -eq 0 ] && [ "$build_rc" -eq 0 ]; then
  "$SPIKE_BIN" --extension=cvxif --isa=rv32imc_zicsr "$ELF"
  run_rc=$?
fi

rc=0
for step_rc in "$gcc_rc" "$build_rc" "$run_rc"; do
  if [ "$step_rc" -ne 0 ]; then
    rc="$step_rc"
    break
  fi
done

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
