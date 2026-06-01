#!/bin/bash
cd /home/ibex
set -uo pipefail
set +e

TEST_NAME="pmp_ifetch_flush"
TB_DIR="/home/ibex/.tb_${TEST_NAME}"
SIM_LOG="/home/ibex/${TEST_NAME}_sim.log"
SW_LOG="/home/ibex/${TEST_NAME}_sw_build.log"
RUNTIME_LOG="/home/ibex/ibex_simple_system.log"
SIM_BIN="/home/ibex/build/lowrisc_ibex_ibex_simple_system_0/sim-verilator/Vibex_simple_system"

finish_test() {
  local status="$1"
  local exit_code="$2"

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
  exit "${exit_code}"
}

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/Makefile" <<'EOF'
PROGRAM = pmp_ifetch_flush
PROGRAM_DIR := $(shell dirname $(realpath $(lastword $(MAKEFILE_LIST))))
EXTRA_SRCS := $(PROGRAM_DIR)/test_main.S
include /home/ibex/examples/sw/simple_system/common/common.mk
EOF

cat > "${TB_DIR}/pmp_ifetch_flush.c" <<'EOF'
/* Intentionally empty: main is implemented in pmp_ifetch_flush.S. */
EOF

cat > "${TB_DIR}/test_main.S" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

  .section .text
  .globl main
  .option norvc

main:
  la   a0, blocked_insn
  srli a0, a0, 2
  csrw pmpaddr0, a0
  li   a0, 0x90
  csrw pmpcfg0, a0

blocked_insn:
  j    after_blocked

after_blocked:
  la   a0, no_trap_msg
  call puts
  call sim_halt
1:
  j    1b

  .section .rodata
no_trap_msg:
  .asciz "NO_TRAP\n"
EOF

make -C "${TB_DIR}" CC=riscv64-unknown-elf-gcc ARCH=rv32im > "${SW_LOG}" 2>&1
sw_rc=$?
cat "${SW_LOG}"
if [ ${sw_rc} -ne 0 ]; then
  finish_test "FAIL" "${sw_rc}"
fi

python3 - <<'PY'
from pathlib import Path

path = Path("/home/ibex/examples/simple_system/ibex_simple_system.cc")
text = path.read_text()
old = """std::string SimpleSystem::GetIsaString() const {
  const Vibex_simple_system &top = _top;
  assert(top.ibex_simple_system);

  std::string base = top.ibex_simple_system->RV32E ? "rv32e" : "rv32i";

  std::string extensions;
  if (top.ibex_simple_system->RV32M)
    extensions += "m";

  extensions += "c";

  switch (top.ibex_simple_system->RV32B) {
    case 0:  // RV32BNone
      break;

    case 1:  // RV32BBalanced
      extensions += "_Zba_Zbb_Zbs_XZbf_XZbt";
      break;

    case 2:  // RV32BOTEarlGrey
      extensions += "_Zba_Zbb_Zbc_Zbs_XZbf_XZbp_XZbr_XZbt";
      break;

    case 3:  // RV32BFull
      extensions += "_Zba_Zbb_Zbc_Zbs_XZbe_XZbf_XZbp_XZbr_XZbt";
      break;
  }

  return base + extensions;
}
"""
new = """std::string SimpleSystem::GetIsaString() const {
  return "rv32imc";
}
"""

if new not in text:
    if old not in text:
        raise SystemExit("Failed to apply simple_system compatibility patch")
    path.write_text(text.replace(old, new))
PY
patch_rc=$?
if [ ${patch_rc} -ne 0 ]; then
  finish_test "FAIL" "${patch_rc}"
fi

rm -f "${SIM_LOG}" "${RUNTIME_LOG}" /home/ibex/ibex_simple_system_pcount.csv /home/ibex/trace_core_00000000.log
rm -rf /home/ibex/build/lowrisc_ibex_ibex_simple_system_0

fusesoc --cores-root=. run --target=sim --tool=verilator --setup --build \
  lowrisc:ibex:ibex_simple_system \
  --RV32E=0 --RV32M=ibex_pkg::RV32MFast --PMPEnable=1 > "${SIM_LOG}" 2>&1
build_rc=$?
if [ ${build_rc} -ne 0 ]; then
  cat "${SIM_LOG}"
  finish_test "FAIL" "${build_rc}"
fi

"${SIM_BIN}" --meminit=ram,"${TB_DIR}/pmp_ifetch_flush.elf" >> "${SIM_LOG}" 2>&1
run_rc=$?
cat "${SIM_LOG}"
if [ -f "${RUNTIME_LOG}" ]; then
  echo "--- ${RUNTIME_LOG} ---"
  cat "${RUNTIME_LOG}"
fi

if [ ${run_rc} -eq 0 ] && \
   [ -f "${RUNTIME_LOG}" ] && \
   grep -q "EXCEPTION!!!" "${RUNTIME_LOG}" && \
   grep -q "MCAUSE: 0x00000001" "${RUNTIME_LOG}" && \
   ! grep -q "NO_TRAP" "${RUNTIME_LOG}"; then
  finish_test "PASS" 0
fi

finish_test "FAIL" 1
