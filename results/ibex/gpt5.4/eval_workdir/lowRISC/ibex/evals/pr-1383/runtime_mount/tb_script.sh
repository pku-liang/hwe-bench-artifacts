#!/bin/bash
set -euo pipefail

cd /home/ibex || exit 1

TEST_NAME="decoder_branch_target_alu"
TB_DIR="/home/ibex/.tb/${TEST_NAME}"
BUILD_LOG="${TB_DIR}/build.log"
SIM_LOG="${TB_DIR}/sim.log"

emit_test_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/tb.sv" <<'EOF'
module tb (
  output logic       branch_in_dec_o,
  output logic       bug_seen_o,
  output logic       alu_op_b_observed_o,
  output logic [2:0] imm_b_observed_o
);
  import ibex_pkg::*;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b1;
  logic branch_taken_i = 1'b1;
  logic instr_first_cycle_i = 1'b0;
  logic [31:0] instr_rdata_i = 32'h00208463;
  logic [31:0] instr_rdata_alu_i = 32'h00208463;
  logic illegal_c_insn_i = 1'b0;

  logic illegal_insn_o;
  logic ebrk_insn_o;
  logic mret_insn_o;
  logic dret_insn_o;
  logic ecall_insn_o;
  logic wfi_insn_o;
  logic jump_set_o;
  logic icache_inval_o;
  imm_a_sel_e imm_a_mux_sel_o;
  imm_b_sel_e imm_b_mux_sel_o;
  op_a_sel_e bt_a_mux_sel_o;
  imm_b_sel_e bt_b_mux_sel_o;
  logic [31:0] imm_i_type_o;
  logic [31:0] imm_s_type_o;
  logic [31:0] imm_b_type_o;
  logic [31:0] imm_u_type_o;
  logic [31:0] imm_j_type_o;
  logic [31:0] zimm_rs1_type_o;
  rf_wd_sel_e rf_wdata_sel_o;
  logic rf_we_o;
  logic [4:0] rf_raddr_a_o;
  logic [4:0] rf_raddr_b_o;
  logic [4:0] rf_waddr_o;
  logic rf_ren_a_o;
  logic rf_ren_b_o;
  alu_op_e alu_operator_o;
  op_a_sel_e alu_op_a_mux_sel_o;
  op_b_sel_e alu_op_b_mux_sel_o;
  logic alu_multicycle_o;
  logic mult_en_o;
  logic div_en_o;
  logic mult_sel_o;
  logic div_sel_o;
  md_op_e multdiv_operator_o;
  logic [1:0] multdiv_signed_mode_o;
  logic csr_access_o;
  csr_op_e csr_op_o;
  logic data_req_o;
  logic data_we_o;
  logic [1:0] data_type_o;
  logic data_sign_extension_o;
  logic jump_in_dec_o;

  ibex_decoder #(
    .BranchTargetALU(1'b1)
  ) dut (
    .clk_i,
    .rst_ni,
    .illegal_insn_o,
    .ebrk_insn_o,
    .mret_insn_o,
    .dret_insn_o,
    .ecall_insn_o,
    .wfi_insn_o,
    .jump_set_o,
    .branch_taken_i,
    .icache_inval_o,
    .instr_first_cycle_i,
    .instr_rdata_i,
    .instr_rdata_alu_i,
    .illegal_c_insn_i,
    .imm_a_mux_sel_o,
    .imm_b_mux_sel_o,
    .bt_a_mux_sel_o,
    .bt_b_mux_sel_o,
    .imm_i_type_o,
    .imm_s_type_o,
    .imm_b_type_o,
    .imm_u_type_o,
    .imm_j_type_o,
    .zimm_rs1_type_o,
    .rf_wdata_sel_o,
    .rf_we_o,
    .rf_raddr_a_o,
    .rf_raddr_b_o,
    .rf_waddr_o,
    .rf_ren_a_o,
    .rf_ren_b_o,
    .alu_operator_o,
    .alu_op_a_mux_sel_o,
    .alu_op_b_mux_sel_o,
    .alu_multicycle_o,
    .mult_en_o,
    .div_en_o,
    .mult_sel_o,
    .div_sel_o,
    .multdiv_operator_o,
    .multdiv_signed_mode_o,
    .csr_access_o,
    .csr_op_o,
    .data_req_o,
    .data_we_o,
    .data_type_o,
    .data_sign_extension_o,
    .jump_in_dec_o,
    .branch_in_dec_o
  );

  assign bug_seen_o = branch_in_dec_o && (alu_op_b_mux_sel_o == OP_B_IMM) &&
                      (imm_b_mux_sel_o == IMM_B_B);
  assign alu_op_b_observed_o = alu_op_b_mux_sel_o;
  assign imm_b_observed_o = imm_b_mux_sel_o;
endmodule
EOF

cat > "${TB_DIR}/sim_main.cpp" <<'EOF'
#include "Vtb.h"
#include "verilated.h"

#include <iostream>

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  Vtb top;
  top.eval();

  std::cout << "branch_in_dec=" << static_cast<int>(top.branch_in_dec_o)
            << " alu_op_b=" << static_cast<int>(top.alu_op_b_observed_o)
            << " imm_b=" << static_cast<int>(top.imm_b_observed_o) << std::endl;

  if (!top.branch_in_dec_o) {
    std::cout << "TESTCASE: branch decode not reached" << std::endl;
    return 2;
  }

  if (top.bug_seen_o) {
    std::cout << "TESTCASE: invalid BranchTargetALU operand B combination observed" << std::endl;
    return 1;
  }

  std::cout << "TESTCASE: BranchTargetALU operand B combination is valid" << std::endl;
  return 0;
}
EOF

set +e
verilator -Wall -Wno-fatal -Wno-UNUSED -Wno-DECLFILENAME -Wno-WIDTH \
  --cc --top-module tb --Mdir "${TB_DIR}/obj_dir" \
  -Irtl -Ivendor/lowrisc_ip/ip/prim/rtl \
  rtl/ibex_pkg.sv rtl/ibex_decoder.sv "${TB_DIR}/tb.sv" \
  --exe "${TB_DIR}/sim_main.cpp" --build > "${BUILD_LOG}" 2>&1
build_rc=$?
if [ "${build_rc}" -ne 0 ]; then
  cat "${BUILD_LOG}"
  emit_test_result "FAIL"
  exit "${build_rc}"
fi

"${TB_DIR}/obj_dir/Vtb" > >(tee "${SIM_LOG}") 2> >(tee -a "${SIM_LOG}" >&2)
sim_rc=$?

if [ "${sim_rc}" -eq 0 ]; then
  emit_test_result "PASS"
  exit 0
fi

emit_test_result "FAIL"
exit "${sim_rc:-1}"
