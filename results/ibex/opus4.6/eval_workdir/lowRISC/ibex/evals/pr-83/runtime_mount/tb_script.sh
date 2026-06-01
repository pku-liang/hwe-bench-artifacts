#!/bin/bash
cd /home/ibex

set +e

TEST_NAME="perf_counter_csr_decode"
TB_DIR="/home/ibex/.tb_${TEST_NAME}"
HARNESS="${TB_DIR}/${TEST_NAME}.cpp"
BUILD_DIR="${TB_DIR}/build"
BUILD_LOG="${TB_DIR}/build.log"
RUN_LOG="${TB_DIR}/run.log"

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${HARNESS}" <<'EOF'
#include "Vibex_cs_registers.h"
#include "verilated.h"

#include <cstdint>
#include <cstdio>

static void eval_once(Vibex_cs_registers& top) {
  top.eval();
}

static void tick(Vibex_cs_registers& top) {
  top.clk_i = 0;
  eval_once(top);
  top.clk_i = 1;
  eval_once(top);
  top.clk_i = 0;
  eval_once(top);
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Vibex_cs_registers top;

  top.clk_i = 0;
  top.rst_ni = 0;
  top.core_id_i = 0;
  top.cluster_id_i = 0;
  top.boot_addr_i = 0;
  top.csr_access_i = 0;
  top.csr_addr_i = 0;
  top.csr_wdata_i = 0;
  top.csr_op_i = 0;
  top.debug_cause_i = 0;
  top.debug_csr_save_i = 0;
  top.pc_if_i = 0;
  top.pc_id_i = 0;
  top.csr_save_if_i = 0;
  top.csr_save_id_i = 0;
  top.csr_restore_mret_i = 0;
  top.csr_restore_dret_i = 0;
  top.csr_cause_i = 0;
  top.csr_save_cause_i = 0;
  top.insn_ret_i = 0;
  top.id_valid_i = 0;
  top.is_compressed_i = 0;
  top.is_decoding_i = 0;
  top.imiss_i = 0;
  top.pc_set_i = 0;
  top.jump_i = 0;
  top.branch_i = 0;
  top.branch_taken_i = 0;
  top.mem_load_i = 0;
  top.mem_store_i = 0;
  top.lsu_busy_i = 0;
  eval_once(top);

  tick(top);
  top.rst_ni = 1;
  eval_once(top);

  top.csr_access_i = 1;
  top.csr_addr_i = 0xB03;
  top.csr_wdata_i = 0x12345678;
  top.csr_op_i = 1;
  top.is_decoding_i = 1;
  tick(top);

  top.csr_access_i = 0;
  top.csr_wdata_i = 0;
  top.csr_op_i = 0;
  top.is_decoding_i = 0;
  eval_once(top);

  top.csr_access_i = 1;
  top.csr_addr_i = 0xB03;
  top.csr_op_i = 0;
  eval_once(top);

  const uint32_t readback = top.csr_rdata_o;
  const uint32_t illegal = top.illegal_csr_insn_o;

  std::printf("CHECK readback=0x%08x illegal=%u\n", readback, illegal);

  if ((illegal == 0U) && (readback == 0x12345678U)) {
    std::printf("RUNTIME_CHECK PASS\n");
    return 0;
  }

  std::printf("RUNTIME_CHECK FAIL\n");
  return 1;
}
EOF

timeout 1200 verilator -Wall -Wno-fatal --cc --exe --build \
  --top-module ibex_cs_registers \
  rtl/ibex_defines.sv \
  rtl/ibex_cs_registers.sv \
  "${HARNESS}" \
  -CFLAGS "-std=c++17" \
  -Mdir "${BUILD_DIR}" \
  2>&1 | tee "${BUILD_LOG}"
build_rc=${PIPESTATUS[0]}

if [ "${build_rc}" -eq 0 ]; then
  timeout 1200 "${BUILD_DIR}/Vibex_cs_registers" 2>&1 | tee "${RUN_LOG}"
  run_rc=${PIPESTATUS[0]}
else
  run_rc=${build_rc}
fi

rc=${run_rc}
echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
