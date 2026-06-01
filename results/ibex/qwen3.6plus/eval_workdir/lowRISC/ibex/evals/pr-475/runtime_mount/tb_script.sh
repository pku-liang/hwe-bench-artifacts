#!/bin/bash
set -euo pipefail

cd /home/ibex

TEST_NAME="debug_mode_exception_csr_preservation"
TB_DIR="/home/ibex/.tb_${TEST_NAME}"
BUILD_DIR="${TB_DIR}/obj_dir"
SIM_BIN="${BUILD_DIR}/Vtb_debug_mode_exception"
SIM_LOG="${TB_DIR}/${TEST_NAME}.log"

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/tb_debug_mode_exception.sv" <<'EOF'
module tb_debug_mode_exception (
  input  logic                 clk_i,
  input  logic                 rst_ni,
  input  logic                 csr_access_i,
  input  ibex_pkg::csr_num_e   csr_addr_i,
  input  logic [31:0]          csr_wdata_i,
  input  ibex_pkg::csr_op_e    csr_op_i,
  input  logic                 debug_mode_i,
  input  logic [31:0]          pc_if_i,
  input  logic                 csr_save_if_i,
  input  logic                 csr_save_cause_i,
  input  ibex_pkg::exc_cause_e csr_mcause_i,
  input  logic [31:0]          csr_mtval_i,
  output logic [31:0]          csr_rdata_o
);
  import ibex_pkg::*;

  logic [31:0] hart_id_i = 32'h0;
  ibex_pkg::priv_lvl_e priv_mode_id_o;
  ibex_pkg::priv_lvl_e priv_mode_if_o;
  ibex_pkg::priv_lvl_e priv_mode_lsu_o;
  logic csr_mstatus_tw_o;
  logic [31:0] csr_mtvec_o;
  logic csr_mtvec_init_i = 1'b0;
  logic [31:0] boot_addr_i = 32'h0;
  logic irq_software_i = 1'b0;
  logic irq_timer_i = 1'b0;
  logic irq_external_i = 1'b0;
  logic [14:0] irq_fast_i = 15'h0;
  logic irq_pending_o;
  logic csr_msip_o;
  logic csr_mtip_o;
  logic csr_meip_o;
  logic [14:0] csr_mfip_o;
  logic csr_mstatus_mie_o;
  logic [31:0] csr_mepc_o;
  ibex_pkg::pmp_cfg_t csr_pmp_cfg_o [4];
  logic [33:0] csr_pmp_addr_o [4];
  ibex_pkg::dbg_cause_e debug_cause_i = DBG_CAUSE_NONE;
  logic debug_csr_save_i = 1'b0;
  logic [31:0] csr_depc_o;
  logic debug_single_step_o;
  logic debug_ebreakm_o;
  logic debug_ebreaku_o;
  logic [31:0] pc_id_i = 32'h0;
  logic csr_save_id_i = 1'b0;
  logic csr_restore_mret_i = 1'b0;
  logic csr_restore_dret_i = 1'b0;
  logic illegal_csr_insn_o;
  logic instr_new_id_i;
  logic instr_ret_i = 1'b0;
  logic instr_ret_compressed_i = 1'b0;
  logic imiss_i = 1'b0;
  logic pc_set_i = 1'b0;
  logic jump_i = 1'b0;
  logic branch_i = 1'b0;
  logic branch_taken_i = 1'b0;
  logic mem_load_i = 1'b0;
  logic mem_store_i = 1'b0;
  logic lsu_busy_i = 1'b0;

  assign instr_new_id_i = csr_access_i;

  ibex_cs_registers #(
    .MHPMCounterNum   (8),
    .MHPMCounterWidth (40),
    .PMPEnable        (0),
    .PMPGranularity   (0),
    .PMPNumRegions    (4),
    .RV32E            (0),
    .RV32M            (0)
  ) dut (
    .clk_i,
    .rst_ni,
    .hart_id_i,
    .priv_mode_id_o,
    .priv_mode_if_o,
    .priv_mode_lsu_o,
    .csr_mstatus_tw_o,
    .csr_mtvec_o,
    .csr_mtvec_init_i,
    .boot_addr_i,
    .csr_access_i,
    .csr_addr_i,
    .csr_wdata_i,
    .csr_op_i,
    .csr_rdata_o,
    .irq_software_i,
    .irq_timer_i,
    .irq_external_i,
    .irq_fast_i,
    .irq_pending_o,
    .csr_msip_o,
    .csr_mtip_o,
    .csr_meip_o,
    .csr_mfip_o,
    .csr_mstatus_mie_o,
    .csr_mepc_o,
    .csr_pmp_cfg_o,
    .csr_pmp_addr_o,
    .debug_mode_i,
    .debug_cause_i,
    .debug_csr_save_i,
    .csr_depc_o,
    .debug_single_step_o,
    .debug_ebreakm_o,
    .debug_ebreaku_o,
    .pc_if_i,
    .pc_id_i,
    .csr_save_if_i,
    .csr_save_id_i,
    .csr_restore_mret_i,
    .csr_restore_dret_i,
    .csr_save_cause_i,
    .csr_mcause_i,
    .csr_mtval_i,
    .illegal_csr_insn_o,
    .instr_new_id_i,
    .instr_ret_i,
    .instr_ret_compressed_i,
    .imiss_i,
    .pc_set_i,
    .jump_i,
    .branch_i,
    .branch_taken_i,
    .mem_load_i,
    .mem_store_i,
    .lsu_busy_i
  );
endmodule
EOF

cat > "${TB_DIR}/sim_main.cpp" <<'EOF'
#include <cstdint>
#include <cstdio>
#include <verilated.h>
#include "Vtb_debug_mode_exception.h"

namespace {

constexpr uint32_t CSR_OP_READ = 0;
constexpr uint32_t CSR_MSTATUS = 0x300;
constexpr uint32_t CSR_MEPC = 0x341;
constexpr uint32_t CSR_MCAUSE = 0x342;
constexpr uint32_t CSR_MTVAL = 0x343;
constexpr uint32_t EXC_CAUSE_ILLEGAL_INSN = 0x2;

void tick(Vtb_debug_mode_exception &top) {
  top.clk_i = 0;
  top.eval();
  top.clk_i = 1;
  top.eval();
}

uint32_t read_csr(Vtb_debug_mode_exception &top, uint32_t addr) {
  top.csr_access_i = 0;
  top.csr_op_i = CSR_OP_READ;
  top.csr_wdata_i = 0;
  top.csr_addr_i = addr;
  top.eval();
  return top.csr_rdata_o;
}

}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);

  Vtb_debug_mode_exception top;

  for (int i = 0; i < 3; ++i) {
    tick(top);
  }
  top.rst_ni = 1;
  for (int i = 0; i < 2; ++i) {
    tick(top);
  }

  const uint32_t reset_mstatus = read_csr(top, CSR_MSTATUS);
  if (reset_mstatus != 0x00000080u) {
    std::printf("TB_RESULT: FAIL\n");
    std::printf("TB_RESET unexpected_mstatus=0x%08x\n", reset_mstatus);
    top.final();
    return 1;
  }

  top.debug_mode_i = 1;
  top.csr_mcause_i = EXC_CAUSE_ILLEGAL_INSN;
  top.csr_mtval_i = 0xDEADBEEFu;
  top.pc_if_i = 0x10000040u;
  top.csr_save_if_i = 1;
  top.csr_save_cause_i = 1;
  tick(top);

  top.csr_save_if_i = 0;
  top.csr_save_cause_i = 0;
  top.pc_if_i = 0;
  top.csr_mtval_i = 0;
  tick(top);

  const uint32_t mepc = read_csr(top, CSR_MEPC);
  const uint32_t mcause = read_csr(top, CSR_MCAUSE);
  const uint32_t mtval = read_csr(top, CSR_MTVAL);
  const uint32_t mstatus = read_csr(top, CSR_MSTATUS);

  if ((mepc != 0x00000000u) || (mcause != 0x00000000u) ||
      (mtval != 0x00000000u) || (mstatus != 0x00000080u)) {
    std::printf("TB_RESULT: FAIL\n");
    std::printf("TB_STATE mepc=0x%08x mcause=0x%08x mtval=0x%08x mstatus=0x%08x\n",
                mepc, mcause, mtval, mstatus);
    top.final();
    return 1;
  }

  std::printf("TB_RESULT: PASS\n");
  std::printf("TB_STATE mepc=0x%08x mcause=0x%08x mtval=0x%08x mstatus=0x%08x\n",
              mepc, mcause, mtval, mstatus);
  top.final();
  return 0;
}
EOF

emit_test_result() {
  local status="$1"

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

set +e
verilator --cc --exe --sv -Wall -Wno-fatal \
  --top-module tb_debug_mode_exception \
  --Mdir "${BUILD_DIR}" \
  rtl/ibex_pkg.sv \
  rtl/ibex_cs_registers.sv \
  "${TB_DIR}/tb_debug_mode_exception.sv" \
  "${TB_DIR}/sim_main.cpp" \
  >"${TB_DIR}/build.log" 2>&1
build_rc=$?
if [ "${build_rc}" -eq 0 ]; then
  make -C "${BUILD_DIR}" -f Vtb_debug_mode_exception.mk -j"$(nproc)" \
    Vtb_debug_mode_exception >>"${TB_DIR}/build.log" 2>&1
  build_rc=$?
fi
if [ "${build_rc}" -ne 0 ]; then
  cat "${TB_DIR}/build.log"
  emit_test_result "FAIL"
  exit "${build_rc}"
fi

"${SIM_BIN}" >"${SIM_LOG}" 2>&1
sim_rc=$?
cat "${TB_DIR}/build.log"
cat "${SIM_LOG}"

if [ "${sim_rc}" -eq 0 ] && grep -q 'TB_RESULT: PASS' "${SIM_LOG}"; then
  emit_test_result "PASS"
  exit 0
fi

emit_test_result "FAIL"
exit 1
