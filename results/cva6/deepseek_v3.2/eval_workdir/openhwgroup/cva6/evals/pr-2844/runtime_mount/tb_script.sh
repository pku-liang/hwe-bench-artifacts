#!/bin/bash
set -euo pipefail

cd /home/cva6 || exit 1

if [[ -f /home/cva6/.cva6_tools_env.sh ]]; then
  # shellcheck disable=SC1091
  source /home/cva6/.cva6_tools_env.sh
elif [[ -f /etc/cva6_tools_path.sh ]]; then
  # shellcheck disable=SC1091
  source /etc/cva6_tools_path.sh
fi

export PATH="/tools/verilator/bin:${PATH}"

TB_NAME="cvxif_exception_fields"
TB_DIR="/home/cva6/.tb_${TB_NAME}"
OBJ_DIR="$TB_DIR/obj_dir"
TB_SV="$TB_DIR/ex_stage_cvxif_exception_tb.sv"
BUILD_LOG="$TB_DIR/build.log"
RUN_LOG="$TB_DIR/run.log"
TOP_BIN="$OBJ_DIR/Vex_stage_cvxif_exception_tb"
VERILATOR_CMD="/tools/verilator/bin/verilator"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_SV" <<'EOF'
`include "cvxif_types.svh"

module alu #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter bit HasBranch = 1'b1,
    parameter type fu_data_t = logic
) (
    input logic clk_i,
    input logic rst_ni,
    input fu_data_t fu_data_i,
    output logic [CVA6Cfg.XLEN-1:0] result_o,
    output logic alu_branch_res_o
);
  assign result_o = '0;
  assign alu_branch_res_o = 1'b0;
endmodule

module branch_unit #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type bp_resolve_t = logic,
    parameter type branchpredict_sbe_t = logic,
    parameter type exception_t = logic,
    parameter type fu_data_t = logic
) (
    input logic clk_i,
    input logic rst_ni,
    input logic v_i,
    input logic debug_mode_i,
    input fu_data_t fu_data_i,
    input logic [CVA6Cfg.VLEN-1:0] pc_i,
    input logic is_zcmt_i,
    input logic is_compressed_instr_i,
    input logic branch_valid_i,
    input logic branch_comp_res_i,
    output logic [CVA6Cfg.VLEN-1:0] branch_result_o,
    input branchpredict_sbe_t branch_predict_i,
    output bp_resolve_t resolved_branch_o,
    output logic resolve_branch_o,
    output exception_t branch_exception_o
);
  assign branch_result_o = '0;
  assign resolved_branch_o = '0;
  assign resolve_branch_o = 1'b0;
  assign branch_exception_o = '0;
endmodule

module csr_buffer #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type fu_data_t = logic
) (
    input logic clk_i,
    input logic rst_ni,
    input logic flush_i,
    input fu_data_t fu_data_i,
    output logic csr_ready_o,
    input logic csr_valid_i,
    output logic [CVA6Cfg.XLEN-1:0] csr_result_o,
    input logic csr_commit_i,
    output logic [11:0] csr_addr_o
);
  assign csr_ready_o = 1'b1;
  assign csr_result_o = '0;
  assign csr_addr_o = '0;
endmodule

module mult #(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type fu_data_t = logic
) (
    input logic clk_i,
    input logic rst_ni,
    input logic flush_i,
    input fu_data_t fu_data_i,
    input logic mult_valid_i,
    output logic [CVA6Cfg.XLEN-1:0] result_o,
    output logic mult_valid_o,
    output logic mult_ready_o,
    output logic [CVA6Cfg.TRANS_ID_BITS-1:0] mult_trans_id_o
);
  assign result_o = '0;
  assign mult_valid_o = 1'b0;
  assign mult_ready_o = 1'b1;
  assign mult_trans_id_o = '0;
endmodule

module load_store_unit
  import ariane_pkg::*;
#(
    parameter config_pkg::cva6_cfg_t CVA6Cfg = config_pkg::cva6_cfg_empty,
    parameter type dcache_req_i_t = logic,
    parameter type dcache_req_o_t = logic,
    parameter type exception_t = logic,
    parameter type fu_data_t = logic,
    parameter type icache_areq_t = logic,
    parameter type icache_arsp_t = logic,
    parameter type icache_dreq_t = logic,
    parameter type icache_drsp_t = logic,
    parameter type lsu_ctrl_t = logic,
    parameter type acc_mmu_req_t = logic,
    parameter type acc_mmu_resp_t = logic
) (
    input logic clk_i,
    input logic rst_ni,
    input logic flush_i,
    input logic stall_st_pending_i,
    output logic no_st_pending_o,
    input logic amo_valid_commit_i,
    input logic [31:0] tinst_i,
    input fu_data_t fu_data_i,
    output logic lsu_ready_o,
    input logic lsu_valid_i,
    output logic [CVA6Cfg.TRANS_ID_BITS-1:0] load_trans_id_o,
    output logic [CVA6Cfg.XLEN-1:0] load_result_o,
    output logic load_valid_o,
    output exception_t load_exception_o,
    output logic [CVA6Cfg.TRANS_ID_BITS-1:0] store_trans_id_o,
    output logic [CVA6Cfg.XLEN-1:0] store_result_o,
    output logic store_valid_o,
    output exception_t store_exception_o,
    input logic commit_i,
    output logic commit_ready_o,
    input logic [CVA6Cfg.TRANS_ID_BITS-1:0] commit_tran_id_i,
    input logic enable_translation_i,
    input logic enable_g_translation_i,
    input logic en_ld_st_translation_i,
    input logic en_ld_st_g_translation_i,
    input acc_mmu_req_t acc_mmu_req_i,
    output acc_mmu_resp_t acc_mmu_resp_o,
    input icache_arsp_t icache_areq_i,
    output icache_areq_t icache_areq_o,
    input riscv::priv_lvl_t priv_lvl_i,
    input logic v_i,
    input riscv::priv_lvl_t ld_st_priv_lvl_i,
    input logic ld_st_v_i,
    output logic csr_hs_ld_st_inst_o,
    input logic sum_i,
    input logic vs_sum_i,
    input logic mxr_i,
    input logic vmxr_i,
    input logic [CVA6Cfg.PPNW-1:0] satp_ppn_i,
    input logic [CVA6Cfg.ASID_WIDTH-1:0] asid_i,
    input logic [CVA6Cfg.PPNW-1:0] vsatp_ppn_i,
    input logic [CVA6Cfg.ASID_WIDTH-1:0] vs_asid_i,
    input logic [CVA6Cfg.PPNW-1:0] hgatp_ppn_i,
    input logic [CVA6Cfg.VMID_WIDTH-1:0] vmid_i,
    input logic [CVA6Cfg.ASID_WIDTH-1:0] asid_to_be_flushed_i,
    input logic [CVA6Cfg.VMID_WIDTH-1:0] vmid_to_be_flushed_i,
    input logic [CVA6Cfg.VLEN-1:0] vaddr_to_be_flushed_i,
    input logic [CVA6Cfg.GPLEN-1:0] gpaddr_to_be_flushed_i,
    input logic flush_tlb_i,
    input logic flush_tlb_vvma_i,
    input logic flush_tlb_gvma_i,
    output logic itlb_miss_o,
    output logic dtlb_miss_o,
    input dcache_req_o_t [2:0] dcache_req_ports_i,
    output dcache_req_i_t [2:0] dcache_req_ports_o,
    input logic dcache_wbuffer_empty_i,
    input logic dcache_wbuffer_not_ni_i,
    output amo_req_t amo_req_o,
    input amo_resp_t amo_resp_i,
    input riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] pmpcfg_i,
    input logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i,
    output lsu_ctrl_t rvfi_lsu_ctrl_o,
    output logic [CVA6Cfg.PLEN-1:0] rvfi_mem_paddr_o
);
  assign no_st_pending_o = 1'b1;
  assign lsu_ready_o = 1'b1;
  assign load_trans_id_o = '0;
  assign load_result_o = '0;
  assign load_valid_o = 1'b0;
  assign load_exception_o = '0;
  assign store_trans_id_o = '0;
  assign store_result_o = '0;
  assign store_valid_o = 1'b0;
  assign store_exception_o = '0;
  assign commit_ready_o = 1'b1;
  assign acc_mmu_resp_o = '0;
  assign icache_areq_o = '0;
  assign csr_hs_ld_st_inst_o = 1'b0;
  assign itlb_miss_o = 1'b0;
  assign dtlb_miss_o = 1'b0;
  assign dcache_req_ports_o = '{default: '0};
  assign amo_req_o = '0;
  assign rvfi_lsu_ctrl_o = '0;
  assign rvfi_mem_paddr_o = '0;
endmodule

module ex_stage_cvxif_exception_tb;
  import ariane_pkg::*;

  timeunit 1ns;
  timeprecision 1ps;

  function automatic config_pkg::cva6_user_cfg_t mk_cfg();
    config_pkg::cva6_user_cfg_t cfg;
    cfg = cva6_config_pkg::cva6_cfg;
    cfg.RVH = 1'b1;
    cfg.CvxifEn = 1'b1;
    return cfg;
  endfunction

  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(mk_cfg());

  localparam type branchpredict_sbe_t = struct packed {
    cf_t                     cf;
    logic [CVA6Cfg.VLEN-1:0] predict_address;
  };

  localparam type exception_t = struct packed {
    logic [CVA6Cfg.XLEN-1:0]  cause;
    logic [CVA6Cfg.XLEN-1:0]  tval;
    logic [CVA6Cfg.GPLEN-1:0] tval2;
    logic [31:0]              tinst;
    logic                     gva;
    logic                     valid;
  };

  localparam type icache_areq_t = struct packed {
    logic                    fetch_valid;
    logic [CVA6Cfg.PLEN-1:0] fetch_paddr;
    exception_t              fetch_exception;
  };

  localparam type icache_arsp_t = struct packed {
    logic                    fetch_req;
    logic [CVA6Cfg.VLEN-1:0] fetch_vaddr;
  };

  localparam type icache_dreq_t = struct packed {
    logic                    req;
    logic                    kill_s1;
    logic                    kill_s2;
    logic                    spec;
    logic [CVA6Cfg.VLEN-1:0] vaddr;
  };

  localparam type icache_drsp_t = struct packed {
    logic                                ready;
    logic                                valid;
    logic [CVA6Cfg.FETCH_WIDTH-1:0]      data;
    logic [CVA6Cfg.FETCH_USER_WIDTH-1:0] user;
    logic [CVA6Cfg.VLEN-1:0]             vaddr;
    exception_t                          ex;
  };

  localparam type bp_resolve_t = struct packed {
    logic                    valid;
    logic [CVA6Cfg.VLEN-1:0] pc;
    logic [CVA6Cfg.VLEN-1:0] target_address;
    logic                    is_mispredict;
    logic                    is_taken;
    cf_t                     cf_type;
  };

  localparam type lsu_ctrl_t = struct packed {
    logic                             valid;
    logic [CVA6Cfg.VLEN-1:0]          vaddr;
    logic [31:0]                      tinst;
    logic                             hs_ld_st_inst;
    logic                             hlvx_inst;
    logic                             overflow;
    logic                             g_overflow;
    logic [CVA6Cfg.XLEN-1:0]          data;
    logic [(CVA6Cfg.XLEN/8)-1:0]      be;
    fu_t                              fu;
    fu_op                             operation;
    logic [CVA6Cfg.TRANS_ID_BITS-1:0] trans_id;
  };

  localparam type fu_data_t = struct packed {
    fu_t                              fu;
    fu_op                             operation;
    logic [CVA6Cfg.XLEN-1:0]          operand_a;
    logic [CVA6Cfg.XLEN-1:0]          operand_b;
    logic [CVA6Cfg.XLEN-1:0]          imm;
    logic [CVA6Cfg.TRANS_ID_BITS-1:0] trans_id;
  };

  localparam type dcache_req_i_t = struct packed {
    logic [CVA6Cfg.DCACHE_INDEX_WIDTH-1:0] address_index;
    logic [CVA6Cfg.DCACHE_TAG_WIDTH-1:0]   address_tag;
    logic [CVA6Cfg.XLEN-1:0]               data_wdata;
    logic [CVA6Cfg.DCACHE_USER_WIDTH-1:0]  data_wuser;
    logic                                  data_req;
    logic                                  data_we;
    logic [(CVA6Cfg.XLEN/8)-1:0]           data_be;
    logic [1:0]                            data_size;
    logic [CVA6Cfg.DcacheIdWidth-1:0]      data_id;
    logic                                  kill_req;
    logic                                  tag_valid;
  };

  localparam type dcache_req_o_t = struct packed {
    logic                                 data_gnt;
    logic                                 data_rvalid;
    logic [CVA6Cfg.DcacheIdWidth-1:0]     data_rid;
    logic [CVA6Cfg.XLEN-1:0]              data_rdata;
    logic [CVA6Cfg.DCACHE_USER_WIDTH-1:0] data_ruser;
  };

  localparam type acc_mmu_req_t = logic;
  localparam type acc_mmu_resp_t = logic;
  localparam type readregflags_t = `READREGFLAGS_T(CVA6Cfg);
  localparam type writeregflags_t = `WRITEREGFLAGS_T(CVA6Cfg);
  localparam type id_t = `ID_T(CVA6Cfg);
  localparam type hartid_t = `HARTID_T(CVA6Cfg);
  localparam type x_result_t = `X_RESULT_T(CVA6Cfg, hartid_t, id_t, writeregflags_t);

  logic clk_i;
  logic rst_ni;
  logic flush_i;
  logic debug_mode_i;
  logic [CVA6Cfg.NrIssuePorts-1:0][CVA6Cfg.VLEN-1:0] rs1_forwarding_i;
  logic [CVA6Cfg.NrIssuePorts-1:0][CVA6Cfg.VLEN-1:0] rs2_forwarding_i;
  fu_data_t [CVA6Cfg.NrIssuePorts-1:0] fu_data_i;
  logic [CVA6Cfg.VLEN-1:0] pc_i;
  logic is_zcmt_i;
  logic is_compressed_instr_i;
  logic [CVA6Cfg.NrIssuePorts-1:0][31:0] tinst_i;
  logic [CVA6Cfg.XLEN-1:0] flu_result_o;
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] flu_trans_id_o;
  exception_t flu_exception_o;
  logic flu_ready_o;
  logic flu_valid_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] alu_valid_i;
  logic [CVA6Cfg.NrIssuePorts-1:0] branch_valid_i;
  branchpredict_sbe_t branch_predict_i;
  bp_resolve_t resolved_branch_o;
  logic resolve_branch_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] csr_valid_i;
  logic [11:0] csr_addr_o;
  logic csr_commit_i;
  logic [CVA6Cfg.NrIssuePorts-1:0] mult_valid_i;
  logic lsu_ready_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] lsu_valid_i;
  logic load_valid_o;
  logic [CVA6Cfg.XLEN-1:0] load_result_o;
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] load_trans_id_o;
  exception_t load_exception_o;
  logic store_valid_o;
  logic [CVA6Cfg.XLEN-1:0] store_result_o;
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] store_trans_id_o;
  exception_t store_exception_o;
  logic lsu_commit_i;
  logic lsu_commit_ready_o;
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] commit_tran_id_i;
  logic stall_st_pending_i;
  logic no_st_pending_o;
  logic amo_valid_commit_i;
  logic fpu_ready_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] fpu_valid_i;
  logic [1:0] fpu_fmt_i;
  logic [2:0] fpu_rm_i;
  logic [2:0] fpu_frm_i;
  logic [6:0] fpu_prec_i;
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] fpu_trans_id_o;
  logic [CVA6Cfg.XLEN-1:0] fpu_result_o;
  logic fpu_valid_o;
  exception_t fpu_exception_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] alu2_valid_i;
  logic [CVA6Cfg.NrIssuePorts-1:0] x_valid_i;
  logic x_ready_o;
  logic [31:0] x_off_instr_i;
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] x_trans_id_o;
  exception_t x_exception_o;
  logic [CVA6Cfg.XLEN-1:0] x_result_o;
  logic x_valid_o;
  logic x_we_o;
  logic [4:0] x_rd_o;
  logic x_result_valid_i;
  x_result_t x_result_i;
  logic x_result_ready_o;
  logic x_transaction_rejected_i;
  logic acc_valid_i;
  acc_mmu_req_t acc_mmu_req_i;
  acc_mmu_resp_t acc_mmu_resp_o;
  logic enable_translation_i;
  logic enable_g_translation_i;
  logic en_ld_st_translation_i;
  logic en_ld_st_g_translation_i;
  logic flush_tlb_i;
  logic flush_tlb_vvma_i;
  logic flush_tlb_gvma_i;
  riscv::priv_lvl_t priv_lvl_i;
  logic v_i;
  riscv::priv_lvl_t ld_st_priv_lvl_i;
  logic ld_st_v_i;
  logic csr_hs_ld_st_inst_o;
  logic sum_i;
  logic vs_sum_i;
  logic mxr_i;
  logic vmxr_i;
  logic [CVA6Cfg.PPNW-1:0] satp_ppn_i;
  logic [CVA6Cfg.ASID_WIDTH-1:0] asid_i;
  logic [CVA6Cfg.PPNW-1:0] vsatp_ppn_i;
  logic [CVA6Cfg.ASID_WIDTH-1:0] vs_asid_i;
  logic [CVA6Cfg.PPNW-1:0] hgatp_ppn_i;
  logic [CVA6Cfg.VMID_WIDTH-1:0] vmid_i;
  icache_arsp_t icache_areq_i;
  icache_areq_t icache_areq_o;
  dcache_req_o_t [2:0] dcache_req_ports_i;
  dcache_req_i_t [2:0] dcache_req_ports_o;
  logic dcache_wbuffer_empty_i;
  logic dcache_wbuffer_not_ni_i;
  amo_req_t amo_req_o;
  amo_resp_t amo_resp_i;
  logic itlb_miss_o;
  logic dtlb_miss_o;
  riscv::pmpcfg_t [avoid_neg(CVA6Cfg.NrPMPEntries-1):0] pmpcfg_i;
  logic [avoid_neg(CVA6Cfg.NrPMPEntries-1):0][CVA6Cfg.PLEN-3:0] pmpaddr_i;
  lsu_ctrl_t rvfi_lsu_ctrl_o;
  logic [CVA6Cfg.PLEN-1:0] rvfi_mem_paddr_o;

  ex_stage #(
      .CVA6Cfg(CVA6Cfg),
      .bp_resolve_t(bp_resolve_t),
      .branchpredict_sbe_t(branchpredict_sbe_t),
      .dcache_req_i_t(dcache_req_i_t),
      .dcache_req_o_t(dcache_req_o_t),
      .exception_t(exception_t),
      .fu_data_t(fu_data_t),
      .icache_areq_t(icache_areq_t),
      .icache_arsp_t(icache_arsp_t),
      .icache_dreq_t(icache_dreq_t),
      .icache_drsp_t(icache_drsp_t),
      .lsu_ctrl_t(lsu_ctrl_t),
      .x_result_t(x_result_t),
      .acc_mmu_req_t(acc_mmu_req_t),
      .acc_mmu_resp_t(acc_mmu_resp_t)
  ) dut (.*);

  task automatic init_inputs;
    begin
      clk_i = 1'b0;
      rst_ni = 1'b1;
      flush_i = 1'b0;
      debug_mode_i = 1'b0;
      rs1_forwarding_i = '0;
      rs2_forwarding_i = '0;
      fu_data_i = '{default: '0};
      pc_i = '0;
      is_zcmt_i = 1'b0;
      is_compressed_instr_i = 1'b0;
      tinst_i = '0;
      alu_valid_i = '0;
      branch_valid_i = '0;
      branch_predict_i = '0;
      csr_valid_i = '0;
      csr_commit_i = 1'b0;
      mult_valid_i = '0;
      lsu_valid_i = '0;
      lsu_commit_i = 1'b0;
      commit_tran_id_i = '0;
      stall_st_pending_i = 1'b0;
      amo_valid_commit_i = 1'b0;
      fpu_valid_i = '0;
      fpu_fmt_i = '0;
      fpu_rm_i = '0;
      fpu_frm_i = '0;
      fpu_prec_i = '0;
      alu2_valid_i = '0;
      x_valid_i = '0;
      x_off_instr_i = '0;
      x_result_valid_i = 1'b0;
      x_result_i = '0;
      x_transaction_rejected_i = 1'b0;
      acc_valid_i = 1'b0;
      acc_mmu_req_i = '0;
      enable_translation_i = 1'b0;
      enable_g_translation_i = 1'b0;
      en_ld_st_translation_i = 1'b0;
      en_ld_st_g_translation_i = 1'b0;
      flush_tlb_i = 1'b0;
      flush_tlb_vvma_i = 1'b0;
      flush_tlb_gvma_i = 1'b0;
      priv_lvl_i = riscv::PRIV_LVL_M;
      v_i = 1'b0;
      ld_st_priv_lvl_i = riscv::PRIV_LVL_M;
      ld_st_v_i = 1'b0;
      sum_i = 1'b0;
      vs_sum_i = 1'b0;
      mxr_i = 1'b0;
      vmxr_i = 1'b0;
      satp_ppn_i = '0;
      asid_i = '0;
      vsatp_ppn_i = '0;
      vs_asid_i = '0;
      hgatp_ppn_i = '0;
      vmid_i = '0;
      icache_areq_i = '0;
      dcache_req_ports_i = '{default: '0};
      dcache_wbuffer_empty_i = 1'b1;
      dcache_wbuffer_not_ni_i = 1'b0;
      amo_resp_i = '0;
      pmpcfg_i = '{default: '0};
      pmpaddr_i = '0;
    end
  endtask

  task automatic check_case(
      input logic expected_gva,
      input logic [31:0] expected_instr,
      input logic [CVA6Cfg.TRANS_ID_BITS-1:0] expected_id
  );
    begin
      init_inputs();
      v_i = expected_gva;
      x_valid_i[0] = 1'b1;
      x_transaction_rejected_i = 1'b1;
      x_off_instr_i = expected_instr;
      fu_data_i[0].trans_id = expected_id;
      #1;

      if (x_ready_o !== 1'b1) begin
        $fatal(1, "x_ready_o must be asserted");
      end
      if (x_result_ready_o !== 1'b1) begin
        $fatal(1, "x_result_ready_o must be asserted");
      end
      if (x_valid_o !== 1'b1) begin
        $fatal(1, "x_valid_o must be asserted for illegal CVXIF instruction");
      end
      if (x_trans_id_o !== expected_id) begin
        $fatal(1, "x_trans_id_o mismatch got %0d expected %0d", x_trans_id_o, expected_id);
      end
      if (x_exception_o.valid !== 1'b1 || x_exception_o.cause !== riscv::ILLEGAL_INSTR) begin
        $fatal(1, "illegal instruction exception metadata mismatch");
      end
      if (CVA6Cfg.TvalEn && x_exception_o.tval !== expected_instr) begin
        $fatal(1, "tval mismatch got 0x%08x expected 0x%08x", x_exception_o.tval, expected_instr);
      end
      if (x_exception_o.tval2 !== '0) begin
        $fatal(1, "tval2 must be zero, got 0x%0h", x_exception_o.tval2);
      end
      if (x_exception_o.tinst !== '0) begin
        $fatal(1, "tinst must be zero, got 0x%08x", x_exception_o.tinst);
      end
      if (x_exception_o.gva !== expected_gva) begin
        $fatal(1, "gva mismatch got %0d expected %0d", x_exception_o.gva, expected_gva);
      end
    end
  endtask

  initial begin
    check_case(1'b0, 32'hDEAD_BEEF, CVA6Cfg.TRANS_ID_BITS'(1));
    check_case(1'b1, 32'hCAFE_BABE, CVA6Cfg.TRANS_ID_BITS'(2));
    $display("TB_PASS: ex_stage propagates fully initialized CVXIF exception fields");
    $finish;
  end
endmodule
EOF

set +e
unset VERILATOR_BIN VERILATOR_ROOT VERILATOR_INSTALL_DIR

"$VERILATOR_CMD" --binary --timing -sv \
  --x-assign unique --x-initial unique \
  --top-module ex_stage_cvxif_exception_tb \
  --Mdir "$OBJ_DIR" \
  -I/home/cva6/core/include \
  -I/home/cva6/vendor/pulp-platform/common_cells/include \
  -Wno-fatal \
  /home/cva6/core/include/config_pkg.sv \
  /home/cva6/core/include/cv32a6_imac_sv32_config_pkg.sv \
  /home/cva6/core/include/riscv_pkg.sv \
  /home/cva6/core/include/ariane_pkg.sv \
  /home/cva6/core/include/build_config_pkg.sv \
  /home/cva6/core/cvxif_fu.sv \
  /home/cva6/core/ex_stage.sv \
  "$TB_SV" \
  >"$BUILD_LOG" 2>&1
build_rc=$?

run_rc=1
if [[ $build_rc -eq 0 ]]; then
  "$TOP_BIN" >"$RUN_LOG" 2>&1
  run_rc=$?
fi
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ $build_rc -eq 0 && $run_rc -eq 0 ]]; then
  echo "TEST: ${TB_NAME} ... PASS"
else
  echo "TEST: ${TB_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [[ -f "$BUILD_LOG" ]]; then
  cat "$BUILD_LOG"
fi
if [[ -f "$RUN_LOG" ]]; then
  cat "$RUN_LOG"
fi

if [[ $build_rc -ne 0 ]]; then
  exit "$build_rc"
fi
exit "$run_rc"