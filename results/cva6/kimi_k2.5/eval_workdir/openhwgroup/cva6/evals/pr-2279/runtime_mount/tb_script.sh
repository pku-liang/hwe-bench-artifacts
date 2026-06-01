#!/bin/bash
set -u -o pipefail

cd /home/cva6

TEST_NAME="pmpaddr63_csr_access"
TB_CFG_FILE="/home/cva6/core/include/tb64pmp_config_pkg.sv"
TB_DIR="/home/cva6/.tb_pmp64_addronly"
TB_SV="$TB_DIR/tb_csr_regfile_pmpaddr63.sv"
OBJ_DIR="$TB_DIR/obj_dir"
RUN_LOG="$TB_DIR/run.log"
VERILATOR="/tools/verilator/bin/verilator_bin"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_CFG_FILE" <<'EOF'
package cva6_config_pkg;
  localparam CVA6ConfigXlen = 64;
  localparam CVA6ConfigBExtEn = 1;
  localparam CVA6ConfigNrCommitPorts = 1;
  localparam CVA6ConfigRvfiTrace = 1;
  localparam CVA6ConfigAxiIdWidth = 4;
  localparam CVA6ConfigAxiAddrWidth = 64;
  localparam CVA6ConfigAxiDataWidth = 64;
  localparam CVA6ConfigDataUserWidth = 64;
  localparam CVA6ConfigWtDcacheWbufDepth = 2;
  localparam CVA6ConfigSuperscalarEn = 0;
  localparam CVA6ConfigNrScoreboardEntries = 4;
  localparam config_pkg::cva6_user_cfg_t cva6_cfg = '{
      XLEN: unsigned'(CVA6ConfigXlen), FpgaEn: bit'(0), TechnoCut: bit'(0), NrCommitPorts: unsigned'(CVA6ConfigNrCommitPorts),
      AxiAddrWidth: unsigned'(CVA6ConfigAxiAddrWidth), AxiDataWidth: unsigned'(CVA6ConfigAxiDataWidth), AxiIdWidth: unsigned'(CVA6ConfigAxiIdWidth), AxiUserWidth: unsigned'(CVA6ConfigDataUserWidth), MemTidWidth: unsigned'(CVA6ConfigAxiIdWidth), NrLoadBufEntries: unsigned'(2),
      RVF: bit'(0), RVD: bit'(0), XF16: bit'(0), XF16ALT: bit'(0), XF8: bit'(0), RVA: bit'(0), RVB: bit'(CVA6ConfigBExtEn), RVV: bit'(0), RVC: bit'(1), RVH: bit'(0), RVZCB: bit'(1), RVZCMP: bit'(0), XFVec: bit'(0), CvxifEn: bit'(1), RVZiCond: bit'(0), RVZicntr: bit'(1), RVZihpm: bit'(1), NrScoreboardEntries: unsigned'(CVA6ConfigNrScoreboardEntries),
      PerfCounterEn: bit'(0), MmuPresent: bit'(1), RVS: bit'(1), RVU: bit'(1), HaltAddress: 64'h800, ExceptionAddress: 64'h808, RASDepth: unsigned'(2), BTBEntries: unsigned'(0), BHTEntries: unsigned'(32), DmBaseAddress: 64'h0, TvalEn: bit'(0), DirectVecOnly: bit'(1), NrPMPEntries: unsigned'(64), PMPCfgRstVal: {64{64'h0}}, PMPAddrRstVal: {64{64'h0}}, PMPEntryReadOnly: 64'd0,
      NOCType: config_pkg::NOC_TYPE_AXI4_ATOP, NrNonIdempotentRules: unsigned'(2), NonIdempotentAddrBase: 1024'({64'b0, 64'b0}), NonIdempotentLength: 1024'({64'b0, 64'b0}), NrExecuteRegionRules: unsigned'(3), ExecuteRegionAddrBase: 1024'({64'h8000_0000, 64'h1_0000, 64'h0}), ExecuteRegionLength: 1024'({64'h40000000, 64'h10000, 64'h1000}), NrCachedRegionRules: unsigned'(1), CachedRegionAddrBase: 1024'({64'h8000_0000}), CachedRegionLength: 1024'({64'h40000000}),
      MaxOutstandingStores: unsigned'(7), DebugEn: bit'(1), AxiBurstWriteEn: bit'(0), IcacheByteSize: unsigned'(2048), IcacheSetAssoc: unsigned'(2), IcacheLineWidth: unsigned'(128), DCacheType: config_pkg::WT, DcacheByteSize: unsigned'(32768), DcacheSetAssoc: unsigned'(8), DcacheLineWidth: unsigned'(128), DataUserEn: unsigned'(0), WtDcacheWbufDepth: int'(2), FetchUserWidth: unsigned'(64), FetchUserEn: unsigned'(0), InstrTlbEntries: int'(2), DataTlbEntries: int'(2), UseSharedTlb: bit'(1), SharedTlbDepth: int'(64), NrLoadPipeRegs: int'(0), NrStorePipeRegs: int'(0), DcacheIdWidth: int'(1)
  };
endpackage
EOF

cat > "$TB_SV" <<'EOF'
`include "rvfi_types.svh"

module tb_csr_regfile_pmpaddr63;
  import ariane_pkg::*;

  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(cva6_config_pkg::cva6_cfg);
  localparam type rvfi_probes_csr_t = `RVFI_PROBES_CSR_T(CVA6Cfg);
  localparam type branchpredict_sbe_t = struct packed { cf_t cf; logic [CVA6Cfg.VLEN-1:0] predict_address; };
  localparam type exception_t = struct packed { logic [CVA6Cfg.XLEN-1:0] cause; logic [CVA6Cfg.XLEN-1:0] tval; logic [CVA6Cfg.GPLEN-1:0] tval2; logic [31:0] tinst; logic gva; logic valid; };
  localparam type scoreboard_entry_t = struct packed { logic [CVA6Cfg.VLEN-1:0] pc; logic [CVA6Cfg.TRANS_ID_BITS-1:0] trans_id; fu_t fu; fu_op op; logic [REG_ADDR_SIZE-1:0] rs1; logic [REG_ADDR_SIZE-1:0] rs2; logic [REG_ADDR_SIZE-1:0] rd; logic [CVA6Cfg.XLEN-1:0] result; logic valid; logic use_imm; logic use_zimm; logic use_pc; exception_t ex; branchpredict_sbe_t bp; logic is_compressed; logic is_macro_instr; logic is_last_macro_instr; logic is_double_rd_macro_instr; logic vfp; };
  localparam type irq_ctrl_t = struct packed { logic [CVA6Cfg.XLEN-1:0] mie; logic [CVA6Cfg.XLEN-1:0] mip; logic [CVA6Cfg.XLEN-1:0] mideleg; logic [CVA6Cfg.XLEN-1:0] hideleg; logic sie; logic global_enable; };

  localparam logic [11:0] PMPADDR63_ADDR = 12'h3EF;
  localparam logic [CVA6Cfg.XLEN-1:0] PMPADDR63_VAL = 64'h0000_0000_0123_4567;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;
  always #5 clk_i = ~clk_i;

  logic time_irq_i = 1'b0;
  scoreboard_entry_t [CVA6Cfg.NrCommitPorts-1:0] commit_instr_i = '0;
  logic [CVA6Cfg.NrCommitPorts-1:0] commit_ack_i = '0;
  logic [CVA6Cfg.VLEN-1:0] boot_addr_i = '0;
  logic [CVA6Cfg.XLEN-1:0] hart_id_i = '0;
  exception_t ex_i = '0;
  fu_op csr_op_i = ADD;
  logic [11:0] csr_addr_i = '0;
  logic [CVA6Cfg.XLEN-1:0] csr_wdata_i = '0;
  logic dirty_fp_state_i = 1'b0;
  logic csr_write_fflags_i = 1'b0;
  logic dirty_v_state_i = 1'b0;
  logic [CVA6Cfg.VLEN-1:0] pc_i = '0;
  logic [4:0] acc_fflags_ex_i = '0;
  logic acc_fflags_ex_valid_i = 1'b0;
  logic csr_hs_ld_st_inst_i = 1'b0;
  logic [1:0] irq_i = '0;
  logic ipi_i = 1'b0;
  logic debug_req_i = 1'b0;
  logic [CVA6Cfg.XLEN-1:0] perf_data_i = '0;
  logic [CVA6Cfg.XLEN-1:0] csr_rdata_o;
  exception_t csr_exception_o;

  initial begin
    repeat (4) @(posedge clk_i);
    rst_ni = 1'b1;
    repeat (2) @(posedge clk_i);

    csr_addr_i = PMPADDR63_ADDR;
    csr_wdata_i = PMPADDR63_VAL;
    csr_op_i = CSR_WRITE;
    #1;
    if (csr_exception_o.valid) $fatal(1, "pmpaddr63 write raised exception cause=%h", csr_exception_o.cause);

    @(posedge clk_i);
    #1;
    csr_wdata_i = '0;
    csr_op_i = CSR_READ;
    #1;
    if (csr_exception_o.valid) $fatal(1, "pmpaddr63 read raised exception cause=%h", csr_exception_o.cause);
    if (csr_rdata_o[CVA6Cfg.PLEN-3:0] !== PMPADDR63_VAL[CVA6Cfg.PLEN-3:0]) $fatal(1, "pmpaddr63 mismatch got=%h expected=%h", csr_rdata_o, PMPADDR63_VAL);

    $display("TB PASS");
    $finish;
  end

  csr_regfile #(
      .CVA6Cfg(CVA6Cfg),
      .exception_t(exception_t),
      .irq_ctrl_t(irq_ctrl_t),
      .scoreboard_entry_t(scoreboard_entry_t),
      .rvfi_probes_csr_t(rvfi_probes_csr_t)
  ) dut (
      .clk_i(clk_i), .rst_ni(rst_ni), .time_irq_i(time_irq_i), .flush_o(), .halt_csr_o(),
      .commit_instr_i(commit_instr_i), .commit_ack_i(commit_ack_i), .boot_addr_i(boot_addr_i), .hart_id_i(hart_id_i),
      .ex_i(ex_i), .csr_op_i(csr_op_i), .csr_addr_i(csr_addr_i), .csr_wdata_i(csr_wdata_i), .csr_rdata_o(csr_rdata_o),
      .dirty_fp_state_i(dirty_fp_state_i), .csr_write_fflags_i(csr_write_fflags_i), .dirty_v_state_i(dirty_v_state_i), .pc_i(pc_i), .csr_exception_o(csr_exception_o),
      .epc_o(), .eret_o(), .trap_vector_base_o(), .priv_lvl_o(), .v_o(), .acc_fflags_ex_i(acc_fflags_ex_i), .acc_fflags_ex_valid_i(acc_fflags_ex_valid_i),
      .fs_o(), .vfs_o(), .fflags_o(), .frm_o(), .fprec_o(), .vs_o(), .irq_ctrl_o(), .en_translation_o(), .en_g_translation_o(), .en_ld_st_translation_o(), .en_ld_st_g_translation_o(),
      .ld_st_priv_lvl_o(), .ld_st_v_o(), .csr_hs_ld_st_inst_i(csr_hs_ld_st_inst_i), .sum_o(), .vs_sum_o(), .mxr_o(), .vmxr_o(), .satp_ppn_o(), .asid_o(), .vsatp_ppn_o(), .vs_asid_o(), .hgatp_ppn_o(), .vmid_o(),
      .irq_i(irq_i), .ipi_i(ipi_i), .debug_req_i(debug_req_i), .set_debug_pc_o(), .tvm_o(), .tw_o(), .vtw_o(), .tsr_o(), .hu_o(), .debug_mode_o(), .single_step_o(), .icache_en_o(), .dcache_en_o(), .acc_cons_en_o(),
      .perf_addr_o(), .perf_data_o(), .perf_data_i(perf_data_i), .perf_we_o(), .pmpcfg_o(), .pmpaddr_o(), .mcountinhibit_o(), .rvfi_csr_o()
  );
endmodule
EOF

set +e
env CVA6_REPO_DIR=/home/cva6 \
  "$VERILATOR" --binary --timing --sv \
  -Wno-fatal -Wno-WIDTHTRUNC -Wno-WIDTHEXPAND -Wno-LITENDIAN -Wno-WIDTH -Wno-SELRANGE -Wno-LATCH \
  -I/home/cva6/core/include \
  /home/cva6/core/include/config_pkg.sv \
  /home/cva6/core/include/tb64pmp_config_pkg.sv \
  /home/cva6/core/include/riscv_pkg.sv \
  /home/cva6/core/include/ariane_pkg.sv \
  /home/cva6/core/include/build_config_pkg.sv \
  /home/cva6/core/csr_regfile.sv \
  "$TB_SV" \
  --top-module tb_csr_regfile_pmpaddr63 \
  --Mdir "$OBJ_DIR" \
  > "$RUN_LOG" 2>&1
rc=$?

if [ "$rc" -eq 0 ]; then
  "$OBJ_DIR/Vtb_csr_regfile_pmpaddr63" >> "$RUN_LOG" 2>&1
  rc=$?
fi
set -e

cat "$RUN_LOG"
echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"
exit "$rc"
