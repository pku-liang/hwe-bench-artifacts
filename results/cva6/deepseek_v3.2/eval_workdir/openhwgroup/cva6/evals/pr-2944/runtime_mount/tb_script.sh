#!/bin/bash
cd /home/cva6 || exit 1

TEST_NAME="cvxif_off_instr_issue_read_operands"
TB_DIR="/home/cva6/.tb_${TEST_NAME}"
TB_SV="${TB_DIR}/issue_read_operands_tb.sv"
RUN_LOG="${TB_DIR}/run.log"
OBJ_DIR="${TB_DIR}/obj_dir"
TOP="issue_read_operands_tb"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_SV" <<'EOF'
`include "cvxif_types.svh"

module issue_read_operands_tb;
  import ariane_pkg::*;

  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(cva6_config_pkg::cva6_cfg);

  localparam type branchpredict_sbe_t = struct packed {
    cf_t                     cf;
    logic [CVA6Cfg.VLEN-1:0] predict_address;
  };

  localparam type exception_t = struct packed {
    logic [CVA6Cfg.XLEN-1:0] cause;
    logic [CVA6Cfg.XLEN-1:0] tval;
    logic [CVA6Cfg.GPLEN-1:0] tval2;
    logic [31:0] tinst;
    logic gva;
    logic valid;
  };

  localparam type scoreboard_entry_t = struct packed {
    logic [CVA6Cfg.VLEN-1:0] pc;
    logic [CVA6Cfg.TRANS_ID_BITS-1:0] trans_id;
    fu_t fu;
    fu_op op;
    logic [REG_ADDR_SIZE-1:0] rs1;
    logic [REG_ADDR_SIZE-1:0] rs2;
    logic [REG_ADDR_SIZE-1:0] rd;
    logic [CVA6Cfg.XLEN-1:0] result;
    logic valid;
    logic use_imm;
    logic use_zimm;
    logic use_pc;
    exception_t ex;
    branchpredict_sbe_t bp;
    logic is_compressed;
    logic is_macro_instr;
    logic is_last_macro_instr;
    logic is_double_rd_macro_instr;
    logic vfp;
    logic is_zcmt;
  };

  localparam type writeback_t = struct packed {
    logic valid;
    logic [CVA6Cfg.XLEN-1:0] data;
    logic ex_valid;
    logic [CVA6Cfg.TRANS_ID_BITS-1:0] trans_id;
  };

  localparam type fu_data_t = struct packed {
    fu_t fu;
    fu_op operation;
    logic [CVA6Cfg.XLEN-1:0] operand_a;
    logic [CVA6Cfg.XLEN-1:0] operand_b;
    logic [CVA6Cfg.XLEN-1:0] imm;
    logic [CVA6Cfg.TRANS_ID_BITS-1:0] trans_id;
  };

  typedef logic [(CVA6Cfg.NrRgprPorts == 3 ? CVA6Cfg.XLEN : CVA6Cfg.FLen)-1:0] rs3_len_t;

  localparam type readregflags_t = `READREGFLAGS_T(CVA6Cfg);
  localparam type writeregflags_t = `WRITEREGFLAGS_T(CVA6Cfg);
  localparam type id_t = `ID_T(CVA6Cfg);
  localparam type hartid_t = `HARTID_T(CVA6Cfg);
  localparam type x_issue_req_t = `X_ISSUE_REQ_T(CVA6Cfg, hartid_t, id_t);
  localparam type x_issue_resp_t = `X_ISSUE_RESP_T(CVA6Cfg, writeregflags_t, readregflags_t);
  localparam type x_register_t = `X_REGISTER_T(CVA6Cfg, hartid_t, id_t, readregflags_t);
  localparam type x_commit_t = `X_COMMIT_T(CVA6Cfg, hartid_t, id_t);

  localparam type forwarding_t = struct packed {
    logic [CVA6Cfg.NR_SB_ENTRIES-1:0] still_issued;
    logic [CVA6Cfg.TRANS_ID_BITS-1:0] issue_pointer;
    writeback_t [CVA6Cfg.NrWbPorts-1:0] wb;
    scoreboard_entry_t [CVA6Cfg.NR_SB_ENTRIES-1:0] sbe;
  };

  localparam logic [31:0] TRIGGER_INSTR = 32'h0002b007;

  logic clk_i;
  logic rst_ni;
  logic flush_i;
  logic stall_i;
  scoreboard_entry_t [CVA6Cfg.NrIssuePorts-1:0] issue_instr_i;
  scoreboard_entry_t [CVA6Cfg.NrIssuePorts-1:0] issue_instr_i_prev;
  logic [CVA6Cfg.NrIssuePorts-1:0][31:0] orig_instr_i;
  logic [CVA6Cfg.NrIssuePorts-1:0] issue_instr_valid_i;
  logic [CVA6Cfg.NrIssuePorts-1:0] issue_ack_o;
  forwarding_t fwd_i;
  fu_data_t [CVA6Cfg.NrIssuePorts-1:0] fu_data_o;
  logic [CVA6Cfg.NrIssuePorts-1:0][CVA6Cfg.VLEN-1:0] rs1_forwarding_o;
  logic [CVA6Cfg.NrIssuePorts-1:0][CVA6Cfg.VLEN-1:0] rs2_forwarding_o;
  logic [CVA6Cfg.VLEN-1:0] pc_o;
  logic is_zcmt_o;
  logic is_compressed_instr_o;
  logic flu_ready_i;
  logic [CVA6Cfg.NrIssuePorts-1:0] alu_valid_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] branch_valid_o;
  logic [CVA6Cfg.NrIssuePorts-1:0][31:0] tinst_o;
  branchpredict_sbe_t branch_predict_o;
  logic lsu_ready_i;
  logic [CVA6Cfg.NrIssuePorts-1:0] lsu_valid_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] mult_valid_o;
  logic fpu_ready_i;
  logic [CVA6Cfg.NrIssuePorts-1:0] fpu_valid_o;
  logic [1:0] fpu_fmt_o;
  logic [2:0] fpu_rm_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] alu2_valid_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] csr_valid_o;
  logic [CVA6Cfg.NrIssuePorts-1:0] cvxif_valid_o;
  logic cvxif_ready_i;
  logic [31:0] cvxif_off_instr_o;
  logic [CVA6Cfg.XLEN-1:0] hart_id_i;
  logic x_issue_ready_i;
  x_issue_resp_t x_issue_resp_i;
  logic x_issue_valid_o;
  x_issue_req_t x_issue_req_o;
  logic x_register_ready_i;
  logic x_register_valid_o;
  x_register_t x_register_o;
  logic x_commit_valid_o;
  x_commit_t x_commit_o;
  logic x_transaction_accepted_o;
  logic x_transaction_rejected_o;
  logic x_issue_writeback_o;
  logic [CVA6Cfg.TRANS_ID_BITS-1:0] x_id_o;
  logic [CVA6Cfg.NrCommitPorts-1:0][4:0] waddr_i;
  logic [CVA6Cfg.NrCommitPorts-1:0][CVA6Cfg.XLEN-1:0] wdata_i;
  logic [CVA6Cfg.NrCommitPorts-1:0] we_gpr_i;
  logic [CVA6Cfg.NrCommitPorts-1:0] we_fpr_i;
  logic stall_issue_o;
  logic [CVA6Cfg.NrIssuePorts-1:0][CVA6Cfg.XLEN-1:0] rvfi_rs1_o;
  logic [CVA6Cfg.NrIssuePorts-1:0][CVA6Cfg.XLEN-1:0] rvfi_rs2_o;

  issue_read_operands #(
    .CVA6Cfg(CVA6Cfg),
    .branchpredict_sbe_t(branchpredict_sbe_t),
    .fu_data_t(fu_data_t),
    .scoreboard_entry_t(scoreboard_entry_t),
    .forwarding_t(forwarding_t),
    .writeback_t(writeback_t),
    .rs3_len_t(rs3_len_t),
    .x_issue_req_t(x_issue_req_t),
    .x_issue_resp_t(x_issue_resp_t),
    .x_register_t(x_register_t),
    .x_commit_t(x_commit_t)
  ) dut (
    .clk_i(clk_i),
    .rst_ni(rst_ni),
    .flush_i(flush_i),
    .stall_i(stall_i),
    .issue_instr_i(issue_instr_i),
    .issue_instr_i_prev(issue_instr_i_prev),
    .orig_instr_i(orig_instr_i),
    .issue_instr_valid_i(issue_instr_valid_i),
    .issue_ack_o(issue_ack_o),
    .fwd_i(fwd_i),
    .fu_data_o(fu_data_o),
    .rs1_forwarding_o(rs1_forwarding_o),
    .rs2_forwarding_o(rs2_forwarding_o),
    .pc_o(pc_o),
    .is_zcmt_o(is_zcmt_o),
    .is_compressed_instr_o(is_compressed_instr_o),
    .flu_ready_i(flu_ready_i),
    .alu_valid_o(alu_valid_o),
    .branch_valid_o(branch_valid_o),
    .tinst_o(tinst_o),
    .branch_predict_o(branch_predict_o),
    .lsu_ready_i(lsu_ready_i),
    .lsu_valid_o(lsu_valid_o),
    .mult_valid_o(mult_valid_o),
    .fpu_ready_i(fpu_ready_i),
    .fpu_valid_o(fpu_valid_o),
    .fpu_fmt_o(fpu_fmt_o),
    .fpu_rm_o(fpu_rm_o),
    .alu2_valid_o(alu2_valid_o),
    .csr_valid_o(csr_valid_o),
    .cvxif_valid_o(cvxif_valid_o),
    .cvxif_ready_i(cvxif_ready_i),
    .cvxif_off_instr_o(cvxif_off_instr_o),
    .hart_id_i(hart_id_i),
    .x_issue_ready_i(x_issue_ready_i),
    .x_issue_resp_i(x_issue_resp_i),
    .x_issue_valid_o(x_issue_valid_o),
    .x_issue_req_o(x_issue_req_o),
    .x_register_ready_i(x_register_ready_i),
    .x_register_valid_o(x_register_valid_o),
    .x_register_o(x_register_o),
    .x_commit_valid_o(x_commit_valid_o),
    .x_commit_o(x_commit_o),
    .x_transaction_accepted_o(x_transaction_accepted_o),
    .x_transaction_rejected_o(x_transaction_rejected_o),
    .x_issue_writeback_o(x_issue_writeback_o),
    .x_id_o(x_id_o),
    .waddr_i(waddr_i),
    .wdata_i(wdata_i),
    .we_gpr_i(we_gpr_i),
    .we_fpr_i(we_fpr_i),
    .stall_issue_o(stall_issue_o),
    .rvfi_rs1_o(rvfi_rs1_o),
    .rvfi_rs2_o(rvfi_rs2_o)
  );

  always #5 clk_i = ~clk_i;

  initial begin
    clk_i = 1'b0;
    rst_ni = 1'b0;
    flush_i = 1'b0;
    stall_i = 1'b0;
    issue_instr_i = '{default: '0};
    issue_instr_i_prev = '{default: '0};
    orig_instr_i = '{default: '0};
    issue_instr_valid_i = '0;
    fwd_i = '0;
    flu_ready_i = 1'b1;
    lsu_ready_i = 1'b1;
    fpu_ready_i = 1'b1;
    cvxif_ready_i = 1'b1;
    hart_id_i = '0;
    x_issue_ready_i = 1'b1;
    x_issue_resp_i = '0;
    x_issue_resp_i.accept = 1'b1;
    x_issue_resp_i.register_read = '0;
    x_register_ready_i = 1'b1;
    waddr_i = '0;
    wdata_i = '0;
    we_gpr_i = '0;
    we_fpr_i = '0;

    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;

    issue_instr_i[0].fu = CVXIF;
    issue_instr_i[0].op = OFFLOAD;
    issue_instr_i[0].trans_id = '0;
    issue_instr_i[0].ex.valid = 1'b0;
    orig_instr_i[0] = TRIGGER_INSTR;
    issue_instr_valid_i[0] = 1'b1;

    @(posedge clk_i);
    #1;

    if (issue_ack_o[0] !== 1'b1) begin
      $fatal(1, "Expected issue_ack_o[0]=1, got %0b", issue_ack_o[0]);
    end
    if (cvxif_valid_o[0] !== 1'b1) begin
      $fatal(1, "Expected cvxif_valid_o[0]=1, got %0b", cvxif_valid_o[0]);
    end
    if (cvxif_off_instr_o !== TRIGGER_INSTR) begin
      $fatal(1, "Expected cvxif_off_instr_o=0x%08x, got 0x%08x", TRIGGER_INSTR, cvxif_off_instr_o);
    end

    $display("Observed cvxif_off_instr_o=0x%08x", cvxif_off_instr_o);
    $finish;
  end
endmodule
EOF

if [ -f /etc/cva6_tools_path.sh ]; then
  source /etc/cva6_tools_path.sh
fi
source /etc/cva6_bash_env

set +e
timeout 1200 bash -lc "
  set -euo pipefail
  cd /home/cva6
  source /etc/cva6_bash_env
  source /etc/cva6_tools_path.sh
  export CVA6_REPO_DIR=/home/cva6
  export TARGET_CFG=cv32a60x
  export HPDCACHE_DIR=/home/cva6/core/cache_subsystem/hpdcache
  rm -rf \"$OBJ_DIR\"
  verilator -sv --timing --binary -j \"\${NUM_JOBS:-4}\" \
    -Wno-fatal -Wno-MODDUP -Wno-LITENDIAN -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND \
    -Wno-SELRANGE -Wno-LATCH -Wno-UNOPTFLAT -Wno-DECLFILENAME \
    -Wno-PINCONNECTEMPTY -Wno-UNUSEDSIGNAL \
    -Mdir \"$OBJ_DIR\" \
    --top-module \"$TOP\" \
    -f core/Flist.cva6 \
    \"$TB_SV\"
  \"$OBJ_DIR/V${TOP}\"
" > "$RUN_LOG" 2>&1
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
