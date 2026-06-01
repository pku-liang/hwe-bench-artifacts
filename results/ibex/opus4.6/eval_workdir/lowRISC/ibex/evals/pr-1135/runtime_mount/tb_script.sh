#!/bin/bash
set +e

cd /home/ibex || exit 1

TEST_NAME="fetch_fifo_unaligned_error_pc"
TB_DIR="/home/ibex/.tb_${TEST_NAME}"
BUILD_DIR="${TB_DIR}/build"

mkdir -p "${TB_DIR}" "${BUILD_DIR}"

echo "HWE_BENCH_RESULTS_START"

cat > "${TB_DIR}/tb.cc" <<'EOF'
#include "Vibex_fetch_fifo.h"
#include "verilated.h"

#include <cstdint>
#include <iostream>

namespace {

void eval_low(Vibex_fetch_fifo &top) {
  top.clk_i = 0;
  top.eval();
}

void tick(Vibex_fetch_fifo &top) {
  top.clk_i = 0;
  top.eval();
  top.clk_i = 1;
  top.eval();
}

bool expect_eq(uint32_t actual, uint32_t expected, const char *message) {
  if (actual == expected) {
    return true;
  }

  std::cerr << "TB_FAIL: " << message
            << " expected=0x" << std::hex << expected
            << " actual=0x" << actual << std::dec << std::endl;
  return false;
}

}  // namespace

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  Vibex_fetch_fifo top;

  top.rst_ni = 0;
  top.clear_i = 0;
  top.in_valid_i = 0;
  top.in_addr_i = 0;
  top.in_rdata_i = 0;
  top.in_err_i = 0;
  top.out_ready_i = 1;

  eval_low(top);
  tick(top);
  tick(top);

  top.rst_ni = 1;
  eval_low(top);

  top.clear_i = 1;
  top.in_addr_i = 2;
  tick(top);

  top.clear_i = 0;
  top.in_valid_i = 1;
  top.in_rdata_i = 0x00030000u;
  top.in_err_i = 1;
  eval_low(top);

  std::cout << "OBSERVE out_valid=" << static_cast<int>(top.out_valid_o)
            << " out_addr=0x" << std::hex << top.out_addr_o
            << " out_addr_next=0x" << top.out_addr_next_o
            << " out_err=0x" << static_cast<int>(top.out_err_o)
            << std::dec << std::endl;

  if (!expect_eq(top.out_addr_o, 2u,
                 "unaligned scenario must keep the instruction address at 0x2")) {
    return 1;
  }

  if (!expect_eq(top.out_valid_o, 0u,
                 "errored unaligned 32-bit instruction must wait for its second half")) {
    return 1;
  }

  if (!expect_eq(top.out_addr_next_o, 6u,
                 "errored unaligned 32-bit instruction must increment the PC by 4")) {
    return 1;
  }

  std::cout << "TB_PASS" << std::endl;
  return 0;
}
EOF

verilator --cc --sv -Wno-fatal \
  -Ivendor/lowrisc_ip/prim/rtl \
  --top-module ibex_fetch_fifo \
  rtl/ibex_fetch_fifo.sv \
  --exe "${TB_DIR}/tb.cc" \
  --build \
  -Mdir "${BUILD_DIR}"
rc=$?

if [ $rc -eq 0 ]; then
  "${BUILD_DIR}/Vibex_fetch_fifo"
  rc=$?
fi

if [ $rc -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi

echo "HWE_BENCH_RESULTS_END"

exit $rc
