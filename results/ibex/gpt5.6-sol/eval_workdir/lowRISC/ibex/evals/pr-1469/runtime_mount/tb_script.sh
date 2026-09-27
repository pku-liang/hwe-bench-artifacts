#!/bin/bash
cd /home/ibex
set +e

export PATH=/tools/verilator/v4.210/bin:/tools/riscv/bin:$PATH

TEST_NAME=branch_predictor_nt_addr
TEST_DIR=/home/ibex/examples/sw/simple_system/${TEST_NAME}
SIM_BIN=/home/ibex/build/lowrisc_ibex_ibex_simple_system_0/sim-verilator/Vibex_simple_system
SIM_STDOUT=/home/ibex/${TEST_NAME}.sim.stdout.log
UART_LOG=/home/ibex/ibex_simple_system.log

report_and_exit() {
  local status="$1"
  local rc="$2"

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
  exit "${rc}"
}

rm -rf "${TEST_DIR}" /home/ibex/build/lowrisc_ibex_ibex_simple_system_0
rm -f "${SIM_STDOUT}" "${UART_LOG}" /home/ibex/ibex_simple_system_pcount.csv /home/ibex/trace_core_00000000.log
mkdir -p "${TEST_DIR}"

cat > "${TEST_DIR}/${TEST_NAME}.c" <<'EOF'
#include "simple_system_common.h"

int main(int argc, char **argv) {
  static int x = 25;
  int *x_addr = (int *)&x;

  puts("START\n");

  __asm__ volatile(
      "j skip\n\t"
      "\n\t"
      "predict_to_here:\n\t"
      "j finish\n\t"
      "wfi\n\t"
      "\n\t"
      "skip:\n\t"
      "lw t0, 0(%0)\n\t"
      "beqz t0, predict_to_here\n\t"
      "j finish\n\t"
      "\n\t"
      "finish:\n\t"
      "nop\n\t"
      :
      : "r"(x_addr)
      : "t0", "memory");

  puts("DONE\n");
  return 0;
}
EOF

cat > "${TEST_DIR}/Makefile" <<'EOF'
PROGRAM = branch_predictor_nt_addr
PROGRAM_DIR := $(shell dirname $(realpath $(lastword $(MAKEFILE_LIST))))
include ${PROGRAM_DIR}/../common/common.mk
EOF

make -C "${TEST_DIR}" distclean >/dev/null 2>&1
make -C "${TEST_DIR}"
sw_rc=$?
if [ ${sw_rc} -ne 0 ]; then
  report_and_exit "FAIL" "${sw_rc}"
fi

fusesoc --cores-root=. run --target=sim --tool=verilator --setup --build \
  lowrisc:ibex:ibex_simple_system \
  --RV32E=0 \
  --RV32M=ibex_pkg::RV32MFast \
  --BranchTargetALU=1 \
  --WritebackStage=1 \
  --BranchPredictor=1
build_rc=$?
if [ ${build_rc} -ne 0 ]; then
  report_and_exit "FAIL" "${build_rc}"
fi

timeout 20s "${SIM_BIN}" --meminit=ram,"${TEST_DIR}/${TEST_NAME}.elf" | tee "${SIM_STDOUT}"
sim_rc=${PIPESTATUS[0]}

if [ -f "${UART_LOG}" ]; then
  cat "${UART_LOG}"
fi

if [ ${sim_rc} -eq 0 ] && [ -f "${UART_LOG}" ] && grep -q "DONE" "${UART_LOG}"; then
  report_and_exit "PASS" 0
fi

report_and_exit "FAIL" 1
