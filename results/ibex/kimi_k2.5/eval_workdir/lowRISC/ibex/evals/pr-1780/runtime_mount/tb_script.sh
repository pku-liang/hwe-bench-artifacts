#!/bin/bash

set -uo pipefail

cd /home/ibex

TEST_NAME="pmp_mml_exec_cfg_write_suppression"
TB_DIR="/home/ibex/.tb_${TEST_NAME}"
BUILD_DIR="/home/ibex/build/lowrisc_ibex_${TEST_NAME}_0"
SIM_LOG="${TB_DIR}/sim.log"

finish_test() {
  local status="$1"
  local rc=1

  if [ "${status}" = "PASS" ]; then
    rc=0
  fi

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
  exit "${rc}"
}

rm -rf "${TB_DIR}" "${BUILD_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/${TEST_NAME}.sv" <<'EOF'
module pmp_mml_exec_cfg_write_suppression (
  input  logic clk_i,
  input  logic rst_ni,
  output logic test_done_o,
  output logic test_passed_o
);
  import ibex_pkg::*;

  typedef enum logic [2:0] {
    StWriteMseccfg,
    StWaitMseccfg,
    StCheckMseccfg,
    StWritePmpcfg,
    StWaitPmpcfg,
    StCheckPmpcfg,
    StDone
  } tb_state_e;

  tb_state_e state_q;

  logic               csr_access_i;
  csr_num_e           csr_addr_i;
  logic [31:0]        csr_wdata_i;
  csr_op_e            csr_op_i;
  logic               csr_op_en_i;
  logic [31:0]        csr_rdata_o;
  logic               illegal_csr_insn_o;
  pmp_cfg_t           csr_pmp_cfg_o [4];
  logic [33:0]        csr_pmp_addr_o[4];
  pmp_mseccfg_t       csr_pmp_mseccfg_o;

  logic cfg_write_blocked;

  assign cfg_write_blocked = !csr_pmp_cfg_o[0].lock  &&
                             (csr_pmp_cfg_o[0].mode == PMP_MODE_OFF) &&
                             !csr_pmp_cfg_o[0].exec  &&
                             !csr_pmp_cfg_o[0].write &&
                             !csr_pmp_cfg_o[0].read;

  always_comb begin
    csr_access_i = 1'b0;
    csr_addr_i   = CSR_MSECCFG;
    csr_wdata_i  = 32'h0;
    csr_op_i     = CSR_OP_WRITE;
    csr_op_en_i  = 1'b0;

    unique case (state_q)
      StWriteMseccfg: begin
        csr_access_i = 1'b1;
        csr_addr_i   = CSR_MSECCFG;
        csr_wdata_i  = 32'h1;
        csr_op_en_i  = 1'b1;
      end

      StWritePmpcfg: begin
        csr_access_i = 1'b1;
        csr_addr_i   = CSR_PMPCFG0;
        csr_wdata_i  = 32'h0000_0084;
        csr_op_en_i  = 1'b1;
      end

      default: begin
      end
    endcase
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      state_q        <= StWriteMseccfg;
      test_done_o    <= 1'b0;
      test_passed_o  <= 1'b0;
    end else begin
      unique case (state_q)
        StWriteMseccfg: begin
          state_q <= StWaitMseccfg;
        end

        StWaitMseccfg: begin
          state_q <= StCheckMseccfg;
        end

        StCheckMseccfg: begin
          if (illegal_csr_insn_o || !csr_pmp_mseccfg_o.mml) begin
            $display("SIM_RESULT: FAIL mseccfg write did not latch mml=1");
            test_done_o   <= 1'b1;
            test_passed_o <= 1'b0;
            state_q       <= StDone;
          end else begin
            state_q <= StWritePmpcfg;
          end
        end

        StWritePmpcfg: begin
          state_q <= StWaitPmpcfg;
        end

        StWaitPmpcfg: begin
          state_q <= StCheckPmpcfg;
        end

        StCheckPmpcfg: begin
          if (illegal_csr_insn_o) begin
            $display("SIM_RESULT: FAIL pmpcfg write raised illegal_csr_insn_o");
            test_done_o   <= 1'b1;
            test_passed_o <= 1'b0;
            state_q       <= StDone;
          end else if (cfg_write_blocked) begin
            $display("SIM_RESULT: PASS disallowed executable locked config was suppressed");
            test_done_o   <= 1'b1;
            test_passed_o <= 1'b1;
            state_q       <= StDone;
          end else begin
            $display("SIM_RESULT: FAIL pmpcfg0 lock=%0d mode=%0d exec=%0d write=%0d read=%0d",
                     csr_pmp_cfg_o[0].lock,
                     csr_pmp_cfg_o[0].mode,
                     csr_pmp_cfg_o[0].exec,
                     csr_pmp_cfg_o[0].write,
                     csr_pmp_cfg_o[0].read);
            test_done_o   <= 1'b1;
            test_passed_o <= 1'b0;
            state_q       <= StDone;
          end
        end

        default: begin
          state_q <= StDone;
        end
      endcase
    end
  end

  ibex_cs_registers #(
    .DbgTriggerEn     (1'b0),
    .ICache           (1'b0),
    .MHPMCounterNum   (0),
    .MHPMCounterWidth (40),
    .PMPEnable        (1'b1),
    .PMPGranularity   (0),
    .PMPNumRegions    (4),
    .RV32E            (1'b0),
    .RV32M            (ibex_pkg::RV32MFast),
    .RV32B            (ibex_pkg::RV32BNone)
  ) dut (
    .clk_i                   (clk_i),
    .rst_ni                  (rst_ni),
    .hart_id_i               (32'h0),
    .priv_mode_id_o          (),
    .priv_mode_lsu_o         (),
    .csr_mstatus_tw_o        (),
    .csr_mtvec_o             (),
    .csr_mtvec_init_i        (1'b0),
    .boot_addr_i             (32'h0),
    .csr_access_i            (csr_access_i),
    .csr_addr_i              (csr_addr_i),
    .csr_wdata_i             (csr_wdata_i),
    .csr_op_i                (csr_op_i),
    .csr_op_en_i             (csr_op_en_i),
    .csr_rdata_o             (csr_rdata_o),
    .irq_software_i          (1'b0),
    .irq_timer_i             (1'b0),
    .irq_external_i          (1'b0),
    .irq_fast_i              (15'h0),
    .nmi_mode_i              (1'b0),
    .irq_pending_o           (),
    .irqs_o                  (),
    .csr_mstatus_mie_o       (),
    .csr_mepc_o              (),
    .csr_mtval_o             (),
    .csr_pmp_cfg_o           (csr_pmp_cfg_o),
    .csr_pmp_addr_o          (csr_pmp_addr_o),
    .csr_pmp_mseccfg_o       (csr_pmp_mseccfg_o),
    .debug_mode_i            (1'b0),
    .debug_cause_i           (ibex_pkg::DBG_CAUSE_NONE),
    .debug_csr_save_i        (1'b0),
    .csr_depc_o              (),
    .debug_single_step_o     (),
    .debug_ebreakm_o         (),
    .debug_ebreaku_o         (),
    .trigger_match_o         (),
    .pc_if_i                 (32'h0),
    .pc_id_i                 (32'h0),
    .pc_wb_i                 (32'h0),
    .data_ind_timing_o       (),
    .dummy_instr_en_o        (),
    .dummy_instr_mask_o      (),
    .dummy_instr_seed_en_o   (),
    .dummy_instr_seed_o      (),
    .icache_enable_o         (),
    .csr_shadow_err_o        (),
    .csr_save_if_i           (1'b0),
    .csr_save_id_i           (1'b0),
    .csr_save_wb_i           (1'b0),
    .csr_restore_mret_i      (1'b0),
    .csr_restore_dret_i      (1'b0),
    .csr_save_cause_i        (1'b0),
    .csr_mcause_i            (ibex_pkg::ExcCauseIrqSoftwareM),
    .csr_mtval_i             (32'h0),
    .illegal_csr_insn_o      (illegal_csr_insn_o),
    .double_fault_seen_o     (),
    .instr_ret_i             (1'b0),
    .instr_ret_compressed_i  (1'b0),
    .instr_ret_spec_i        (1'b0),
    .instr_ret_compressed_spec_i(1'b0),
    .iside_wait_i            (1'b0),
    .jump_i                  (1'b0),
    .branch_i                (1'b0),
    .branch_taken_i          (1'b0),
    .mem_load_i              (1'b0),
    .mem_store_i             (1'b0),
    .dside_wait_i            (1'b0),
    .mul_wait_i              (1'b0),
    .div_wait_i              (1'b0)
  );

endmodule
EOF

cat > "${TB_DIR}/${TEST_NAME}.cc" <<'EOF'
#include "Vpmp_mml_exec_cfg_write_suppression.h"
#include "sim_ctrl_extension.h"
#include "verilated_toplevel.h"
#include "verilator_sim_ctrl.h"

class PmpMmlExecCfgWriteSuppressionTB : public SimCtrlExtension {
 public:
  explicit PmpMmlExecCfgWriteSuppressionTB(
      pmp_mml_exec_cfg_write_suppression *top)
      : top_(top) {}

  void OnClock(unsigned long sim_time) override {
    (void)sim_time;
    if (top_->test_done_o) {
      VerilatorSimCtrl::GetInstance().RequestStop(top_->test_passed_o);
    }
  }

 private:
  pmp_mml_exec_cfg_write_suppression *top_;
};

int main(int argc, char **argv) {
  pmp_mml_exec_cfg_write_suppression top;

  VerilatorSimCtrl &simctrl = VerilatorSimCtrl::GetInstance();
  simctrl.SetTop(&top, &top.clk_i, &top.rst_ni,
                 VerilatorSimCtrlFlags::ResetPolarityNegative);

  PmpMmlExecCfgWriteSuppressionTB extension(&top);
  simctrl.RegisterExtension(&extension);

  return simctrl.Exec(argc, argv).first;
}
EOF

cat > "${TB_DIR}/${TEST_NAME}.core" <<'EOF'
CAPI=2:
name: "lowrisc:ibex:pmp_mml_exec_cfg_write_suppression"
description: "Minimal Verilator TB for ePMP MML executable config suppression"

filesets:
  files_rtl:
    depend:
      - lowrisc:ibex:ibex_core
    files:
      - pmp_mml_exec_cfg_write_suppression.sv
    file_type: systemVerilogSource

  files_dv_verilator:
    depend:
      - lowrisc:dv_verilator:simutil_verilator
    files:
      - pmp_mml_exec_cfg_write_suppression.cc
    file_type: cppSource

targets:
  sim:
    default_tool: verilator
    filesets:
      - files_rtl
      - files_dv_verilator
    toplevel: pmp_mml_exec_cfg_write_suppression
    tools:
      verilator:
        mode: cc
        verilator_options:
          - '--trace'
          - '--trace-fst'
          - '--trace-structs'
          - '--trace-params'
          - '--trace-max-array 1024'
          - '-CFLAGS "-std=c++14 -Wall -DVM_TRACE_FMT_FST -DTOPLEVEL_NAME=pmp_mml_exec_cfg_write_suppression -g -O0"'
          - '-LDFLAGS "-pthread -lutil -lelf"'
          - "-Wall"
          - "-Wno-fatal"
EOF

if ! fusesoc --cores-root=. --cores-root="${TB_DIR}" run --target=sim --tool=verilator --setup --build \
  lowrisc:ibex:pmp_mml_exec_cfg_write_suppression; then
  finish_test "FAIL"
fi

SIM_BIN="$(find "${BUILD_DIR}" -path '*/sim-verilator/Vpmp_mml_exec_cfg_write_suppression' | head -n 1)"
if [ -z "${SIM_BIN}" ]; then
  finish_test "FAIL"
fi

set +e
"${SIM_BIN}" | tee "${SIM_LOG}"
rc=${PIPESTATUS[0]}
set -e

if [ "${rc}" -eq 0 ]; then
  finish_test "PASS"
fi

finish_test "FAIL"
