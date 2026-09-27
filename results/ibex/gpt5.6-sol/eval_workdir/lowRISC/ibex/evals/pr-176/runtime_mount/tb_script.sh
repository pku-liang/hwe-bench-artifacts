#!/bin/bash
set -uo pipefail

cd /home/ibex

TEST_NAME="decoder_lwu_illegal"
TB_DIR="/home/ibex/.mswe_${TEST_NAME}"
TB_SRC="${TB_DIR}/tb_${TEST_NAME}.sv"
TB_MAIN="${TB_DIR}/sim_main.cpp"
BUILD_DIR="${TB_DIR}/build"
SIM_LOG="${TB_DIR}/${TEST_NAME}.log"

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}" "${BUILD_DIR}"

cat > "${TB_SRC}" <<'EOF'
module tb (
  input logic [31:0] instr_i,
  output logic       illegal_o
);
  import ibex_defines::*;

  logic                     illegal_insn_o;
  logic                     ebrk_insn_o;
  logic                     mret_insn_o;
  logic                     dret_insn_o;
  logic                     ecall_insn_o;
  logic                     wfi_insn_o;
  logic                     jump_set_o;
  imm_a_sel_e               imm_a_mux_sel_o;
  imm_b_sel_e               imm_b_mux_sel_o;
  logic [31:0]              imm_i_type_o;
  logic [31:0]              imm_s_type_o;
  logic [31:0]              imm_b_type_o;
  logic [31:0]              imm_u_type_o;
  logic [31:0]              imm_j_type_o;
  logic [31:0]              zimm_rs1_type_o;
  rf_wd_sel_e               regfile_wdata_sel_o;
  logic                     regfile_we_o;
  logic [4:0]               regfile_raddr_a_o;
  logic [4:0]               regfile_raddr_b_o;
  logic [4:0]               regfile_waddr_o;
  alu_op_e                  alu_operator_o;
  op_a_sel_e                alu_op_a_mux_sel_o;
  op_b_sel_e                alu_op_b_mux_sel_o;
  logic                     mult_en_o;
  logic                     div_en_o;
  md_op_e                   multdiv_operator_o;
  logic [1:0]               multdiv_signed_mode_o;
  logic                     csr_access_o;
  csr_op_e                  csr_op_o;
  logic                     csr_status_o;
  logic                     data_req_o;
  logic                     data_we_o;
  logic [1:0]               data_type_o;
  logic                     data_sign_extension_o;
  logic [1:0]               data_reg_offset_o;
  logic                     jump_in_dec_o;
  logic                     branch_in_dec_o;

  ibex_decoder dut (
    .illegal_insn_o(illegal_insn_o),
    .ebrk_insn_o(ebrk_insn_o),
    .mret_insn_o(mret_insn_o),
    .dret_insn_o(dret_insn_o),
    .ecall_insn_o(ecall_insn_o),
    .wfi_insn_o(wfi_insn_o),
    .jump_set_o(jump_set_o),
    .instr_new_i(1'b1),
    .instr_rdata_i(instr_i),
    .illegal_c_insn_i(1'b0),
    .imm_a_mux_sel_o(imm_a_mux_sel_o),
    .imm_b_mux_sel_o(imm_b_mux_sel_o),
    .imm_i_type_o(imm_i_type_o),
    .imm_s_type_o(imm_s_type_o),
    .imm_b_type_o(imm_b_type_o),
    .imm_u_type_o(imm_u_type_o),
    .imm_j_type_o(imm_j_type_o),
    .zimm_rs1_type_o(zimm_rs1_type_o),
    .regfile_wdata_sel_o(regfile_wdata_sel_o),
    .regfile_we_o(regfile_we_o),
    .regfile_raddr_a_o(regfile_raddr_a_o),
    .regfile_raddr_b_o(regfile_raddr_b_o),
    .regfile_waddr_o(regfile_waddr_o),
    .alu_operator_o(alu_operator_o),
    .alu_op_a_mux_sel_o(alu_op_a_mux_sel_o),
    .alu_op_b_mux_sel_o(alu_op_b_mux_sel_o),
    .mult_en_o(mult_en_o),
    .div_en_o(div_en_o),
    .multdiv_operator_o(multdiv_operator_o),
    .multdiv_signed_mode_o(multdiv_signed_mode_o),
    .csr_access_o(csr_access_o),
    .csr_op_o(csr_op_o),
    .csr_status_o(csr_status_o),
    .data_req_o(data_req_o),
    .data_we_o(data_we_o),
    .data_type_o(data_type_o),
    .data_sign_extension_o(data_sign_extension_o),
    .data_reg_offset_o(data_reg_offset_o),
    .jump_in_dec_o(jump_in_dec_o),
    .branch_in_dec_o(branch_in_dec_o)
  );
  assign illegal_o = illegal_insn_o;
endmodule
EOF

cat > "${TB_MAIN}" <<'EOF'
#include "Vtb.h"
#include "verilated.h"

#include <cstdint>
#include <cstdio>

static bool check_instr(Vtb& top, uint32_t instr, bool expected_illegal, const char* name) {
  top.instr_i = instr;
  top.eval();

  bool got_illegal = top.illegal_o != 0;
  if (got_illegal != expected_illegal) {
    std::printf("CHECK_FAIL name=%s expected_illegal=%d got=%d instr=%08x\n",
                name, expected_illegal ? 1 : 0, got_illegal ? 1 : 0, instr);
    return false;
  }

  std::printf("CHECK_PASS name=%s illegal=%d instr=%08x\n",
              name, got_illegal ? 1 : 0, instr);
  return true;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);

  Vtb top;
  bool ok = true;

  ok &= check_instr(top, 0x00012083u, false, "lw");
  ok &= check_instr(top, 0x00016083u, true, "lwu");

  if (!ok) {
    top.final();
    return 1;
  }

  std::puts("DECODER_PASS");
  top.final();
  return 0;
}
EOF

set +e
verilator --cc --exe --build --top-module tb \
  -Wno-fatal \
  -Mdir "${BUILD_DIR}" \
  rtl/ibex_defines.sv rtl/ibex_decoder.sv "${TB_SRC}" "${TB_MAIN}" \
  > "${SIM_LOG}" 2>&1
build_rc=$?

if [ "${build_rc}" -eq 0 ]; then
  "${BUILD_DIR}/Vtb" >> "${SIM_LOG}" 2>&1
  run_rc=$?
else
  run_rc=${build_rc}
fi

cat "${SIM_LOG}"

echo "HWE_BENCH_RESULTS_START"

if [ "${build_rc}" -eq 0 ] && [ "${run_rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
  result_rc=0
else
  echo "TEST: ${TEST_NAME} ... FAIL"
  if [ "${run_rc}" -ne 0 ]; then
    result_rc="${run_rc}"
  else
    result_rc="${build_rc}"
  fi
fi

echo "HWE_BENCH_RESULTS_END"
exit "${result_rc}"
