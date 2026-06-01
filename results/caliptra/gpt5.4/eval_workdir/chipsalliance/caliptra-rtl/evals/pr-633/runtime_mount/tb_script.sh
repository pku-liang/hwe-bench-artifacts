#!/bin/bash
set -uo pipefail

cd /home/caliptra-rtl

TEST_NAME="hwe_smepmp_pmpcfg_mask"
TEST_LABEL="smepmp_pmpcfg_mask"
TEST_DIR="/home/caliptra-rtl/src/integration/test_suites/${TEST_NAME}"
RUN_DIR="/home/caliptra-rtl/.hwebench_${TEST_NAME}"
RUN_LOG="${RUN_DIR}/${TEST_NAME}.log"

emit_result() {
  echo "TEST: ${TEST_LABEL} ... $1"
}

install -d "${TEST_DIR}" "${RUN_DIR}"

cp /home/caliptra-rtl/src/integration/test_suites/smoke_test_hw_config/caliptra_isr.h \
  "${TEST_DIR}/caliptra_isr.h"

cat > "${TEST_DIR}/${TEST_NAME}.c" <<'EOF'
// SPDX-License-Identifier: Apache-2.0
#include "caliptra_defines.h"
#include "caliptra_isr.h"
#include "printf.h"
#include "riscv-csr.h"
#include <stdint.h>

volatile uint32_t *stdout = (uint32_t *)STDOUT;
volatile uint32_t intr_count = 0;
enum printf_verbosity verbosity_g = LOW;
volatile caliptra_intr_received_s cptra_intr_rcv = {0};

static void fail_test(uint32_t observed, uint32_t expected)
{
    VPRINTF(FATAL,
            "Observed pmpcfg0 low byte 0x%x, expected 0x%x after writing an illegal R=0/W=1 encoding\n",
            observed & 0xffu,
            expected & 0xffu);
    SEND_STDOUT_CTRL(0x1);
    while (1) {
    }
}

void main(void)
{
    uint32_t observed;

    VPRINTF(LOW, "Checking PMP WARL masking when SMEPMP is disabled\n");

    csr_write_pmpcfg0(0x00000000u);
    observed = csr_read_pmpcfg0();
    VPRINTF(LOW, "Initial pmpcfg0 = 0x%x\n", observed);

    csr_write_pmpcfg0(0x00000002u);
    observed = csr_read_pmpcfg0();
    VPRINTF(LOW, "pmpcfg0 after writing 0x2 = 0x%x\n", observed);

    if ((observed & 0xffu) != 0x00u) {
        fail_test(observed, 0x00u);
    }

    VPRINTF(LOW, "Observed expected PMP WARL masking with SMEPMP disabled\n");
    SEND_STDOUT_CTRL(0xff);
    while (1) {
    }
}
EOF

echo "HWE_BENCH_RESULTS_START"

status=1
if timeout 1500 make -C "${RUN_DIR}" -f /home/caliptra-rtl/tools/scripts/Makefile TESTNAME="${TEST_NAME}" verilator 2>&1 | tee "${RUN_LOG}"; then
  if [[ -f "${RUN_DIR}/verilator_sim.log" ]] && grep -Fq "* TESTCASE PASSED" "${RUN_DIR}/verilator_sim.log"; then
    emit_result "PASS"
    status=0
  elif [[ -f "${RUN_DIR}/verilator_sim.log" ]] && grep -Fq "* TESTCASE FAILED" "${RUN_DIR}/verilator_sim.log"; then
    emit_result "FAIL"
  else
    echo "[ERROR] Simulation completed without a recognizable pass/fail marker"
    emit_result "FAIL"
  fi
else
  cmd_status=$?
  if [[ ${cmd_status} -eq 124 ]]; then
    echo "[ERROR] Timed out after 1500 seconds"
  else
    echo "[ERROR] Build or simulation command failed with status ${cmd_status}"
  fi
  emit_result "FAIL"
fi

echo "HWE_BENCH_RESULTS_END"
exit "${status}"
