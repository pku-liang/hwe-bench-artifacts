#!/bin/bash
cd /home/cva6 || exit 2

set -u
set -o pipefail

TEST_NAME="pmpcfg1_write_readback"
TB_DIR="/home/cva6/.tb_${TEST_NAME}"
TB_SV="$TB_DIR/csr_regfile_pmpcfg1_tb.sv"
RUNNER="$TB_DIR/run_tb.sh"
BUILD_LOG="$TB_DIR/build.log"
RUN_LOG="$TB_DIR/run.log"

mkdir -p "$TB_DIR"

cat > "$TB_SV" <<'EOF'
`timescale 1ns/1ps
`include "rvfi_types.svh"

module csr_regfile_pmpcfg1_tb;
  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(
      cva6_config_pkg::cva6_cfg
  );

  typedef struct packed {
    ariane_pkg::cf_t             cf;
    logic [CVA6Cfg.VLEN-1:0]     predict_address;
  } branchpredict_sbe_t;

  typedef struct packed {
    logic [CVA6Cfg.XLEN-1:0]     cause;
    logic [CVA6Cfg.XLEN-1:0]     tval;
    logic [CVA6Cfg.GPLEN-1:0]    tval2;
    logic [31:0]                 tinst;
    logic                        gva;
    logic                        valid;
  } exception_t;

  typedef struct packed {
    logic [CVA6Cfg.XLEN-1:0]     mie;
    logic [CVA6Cfg.XLEN-1:0]     mip;
    logic [CVA6Cfg.XLEN-1:0]     mideleg;
    logic [CVA6Cfg.XLEN-1:0]     hideleg;
    logic                        sie;
    logic                        global_enable;
  } irq_ctrl_t;

  typedef struct packed {
    logic [CVA6Cfg.VLEN-1:0]              pc;
    logic [CVA6Cfg.TRANS_ID_BITS-1:0]     trans_id;
    ariane_pkg::fu_t                      fu;
    ariane_pkg::fu_op                     op;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rs1;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rs2;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rd;
    logic [CVA6Cfg.XLEN-1:0]              result;
    logic                                 valid;
    logic                                 use_imm;
    logic                                 use_zimm;
    logic                                 use_pc;
    exception_t                           ex;
    branchpredict_sbe_t                   bp;
    logic                                 is_compressed;
    logic                                 is_macro_instr;
    logic                                 is_last_macro_instr;
    logic                                 is_double_rd_macro_instr;
    logic                                 vfp;
  } scoreboard_entry_t;

  typedef `RVFI_PROBES_CSR_T(CVA6Cfg) rvfi_probes_csr_t;

  logic clk_i;
  logic rst_ni;
  logic time_irq_i;
  logic flush_o;
  logic halt_csr_o;
  scoreboard_entry_t [CVA6Cfg.NrCommitPorts-1:0] commit_instr_i;
  logic [CVA6Cfg.NrCommitPorts-1:0] commit_ack_i;
  logic [CVA6Cfg.VLEN-1:0] boot_addr_i;
  logic [CVA6Cfg.XLEN-1:0] hart_id_i;
  exception_t ex_i;
  ariane_pkg::fu_op csr_op_i;
  logic [11:0] csr_addr_i;
  logic [CVA6Cfg.XLEN-1:0] csr_wdata_i;
  logic [CVA6Cfg.XLEN-1:0] csr_rdata_o;
  logic dirty_fp_state_i;
  logic csr_write_fflags_i;
  logic dirty_v_state_i;
  logic [CVA6Cfg.VLEN-1:0] pc_i;
  exception_t csr_exception_o;
  logic [CVA6Cfg.VLEN-1:0] epc_o;
  logic eret_o;
  logic [CVA6Cfg.VLEN-1:0] trap_vector_base_o;
  riscv::priv_lvl_t priv_lvl_o;
  logic v_o;
  logic [4:0] acc_fflags_ex_i;
  logic acc_fflags_ex_valid_i;
  riscv::xs_t fs_o;
  riscv::xs_t vfs_o;
  logic [4:0] fflags_o;
  logic [2:0] frm_o;
  logic [6:0] fprec_o;
  riscv::xs_t vs_o;
  irq_ctrl_t irq_ctrl_o;
  logic en_translation_o;
  logic en_g_translation_o;
  logic en_ld_st_translation_o;
  logic en_ld_st_g_translation_o;
  riscv::priv_lvl_t ld_st_priv_lvl_o;
  logic ld_st_v_o;
  logic csr_hs_ld_st_inst_i;
  logic sum_o;
  logic vs_sum_o;
  logic mxr_o;
  logic vmxr_o;
  logic [CVA6Cfg.PPNW-1:0] satp_ppn_o;
  logic [CVA6Cfg.ASID_WIDTH-1:0] asid_o;
  logic [CVA6Cfg.PPNW-1:0] vsatp_ppn_o;
  logic [CVA6Cfg.ASID_WIDTH-1:0] vs_asid_o;
  logic [CVA6Cfg.PPNW-1:0] hgatp_ppn_o;
  logic [CVA6Cfg.VMID_WIDTH-1:0] vmid_o;
  logic [1:0] irq_i;
  logic ipi_i;
  logic debug_req_i;
  logic set_debug_pc_o;
  logic tvm_o;
  logic tw_o;
  logic vtw_o;
  logic tsr_o;
  logic hu_o;
  logic debug_mode_o;
  logic single_step_o;
  logic icache_en_o;
  logic dcache_en_o;
  logic acc_cons_en_o;
  logic [11:0] perf_addr_o;
  logic [CVA6Cfg.XLEN-1:0] perf_data_o;
  logic [CVA6Cfg.XLEN-1:0] perf_data_i;
  logic perf_we_o;
  riscv::pmpcfg_t [CVA6Cfg.NrPMPEntries:0] pmpcfg_o;
  logic [CVA6Cfg.NrPMPEntries:0][CVA6Cfg.PLEN-3:0] pmpaddr_o;
  logic [31:0] mcountinhibit_o;
  rvfi_probes_csr_t rvfi_csr_o;

  localparam logic [31:0] PMPCFG1_PATTERN = 32'h1d1b0d09;
  logic [31:0] observed_pmpcfg1;

  always #5 clk_i = ~clk_i;

  always_comb begin
    observed_pmpcfg1 = {pmpcfg_o[7], pmpcfg_o[6], pmpcfg_o[5], pmpcfg_o[4]};
  end

  csr_regfile #(
      .CVA6Cfg(CVA6Cfg),
      .exception_t(exception_t),
      .irq_ctrl_t(irq_ctrl_t),
      .scoreboard_entry_t(scoreboard_entry_t),
      .rvfi_probes_csr_t(rvfi_probes_csr_t)
  ) dut (
      .clk_i(clk_i),
      .rst_ni(rst_ni),
      .time_irq_i(time_irq_i),
      .flush_o(flush_o),
      .halt_csr_o(halt_csr_o),
      .commit_instr_i(commit_instr_i),
      .commit_ack_i(commit_ack_i),
      .boot_addr_i(boot_addr_i),
      .hart_id_i(hart_id_i),
      .ex_i(ex_i),
      .csr_op_i(csr_op_i),
      .csr_addr_i(csr_addr_i),
      .csr_wdata_i(csr_wdata_i),
      .csr_rdata_o(csr_rdata_o),
      .dirty_fp_state_i(dirty_fp_state_i),
      .csr_write_fflags_i(csr_write_fflags_i),
      .dirty_v_state_i(dirty_v_state_i),
      .pc_i(pc_i),
      .csr_exception_o(csr_exception_o),
      .epc_o(epc_o),
      .eret_o(eret_o),
      .trap_vector_base_o(trap_vector_base_o),
      .priv_lvl_o(priv_lvl_o),
      .v_o(v_o),
      .acc_fflags_ex_i(acc_fflags_ex_i),
      .acc_fflags_ex_valid_i(acc_fflags_ex_valid_i),
      .fs_o(fs_o),
      .vfs_o(vfs_o),
      .fflags_o(fflags_o),
      .frm_o(frm_o),
      .fprec_o(fprec_o),
      .vs_o(vs_o),
      .irq_ctrl_o(irq_ctrl_o),
      .en_translation_o(en_translation_o),
      .en_g_translation_o(en_g_translation_o),
      .en_ld_st_translation_o(en_ld_st_translation_o),
      .en_ld_st_g_translation_o(en_ld_st_g_translation_o),
      .ld_st_priv_lvl_o(ld_st_priv_lvl_o),
      .ld_st_v_o(ld_st_v_o),
      .csr_hs_ld_st_inst_i(csr_hs_ld_st_inst_i),
      .sum_o(sum_o),
      .vs_sum_o(vs_sum_o),
      .mxr_o(mxr_o),
      .vmxr_o(vmxr_o),
      .satp_ppn_o(satp_ppn_o),
      .asid_o(asid_o),
      .vsatp_ppn_o(vsatp_ppn_o),
      .vs_asid_o(vs_asid_o),
      .hgatp_ppn_o(hgatp_ppn_o),
      .vmid_o(vmid_o),
      .irq_i(irq_i),
      .ipi_i(ipi_i),
      .debug_req_i(debug_req_i),
      .set_debug_pc_o(set_debug_pc_o),
      .tvm_o(tvm_o),
      .tw_o(tw_o),
      .vtw_o(vtw_o),
      .tsr_o(tsr_o),
      .hu_o(hu_o),
      .debug_mode_o(debug_mode_o),
      .single_step_o(single_step_o),
      .icache_en_o(icache_en_o),
      .dcache_en_o(dcache_en_o),
      .acc_cons_en_o(acc_cons_en_o),
      .perf_addr_o(perf_addr_o),
      .perf_data_o(perf_data_o),
      .perf_data_i(perf_data_i),
      .perf_we_o(perf_we_o),
      .pmpcfg_o(pmpcfg_o),
      .pmpaddr_o(pmpaddr_o),
      .mcountinhibit_o(mcountinhibit_o),
      .rvfi_csr_o(rvfi_csr_o)
  );

  initial begin
    clk_i = 1'b0;
    rst_ni = 1'b0;
    time_irq_i = 1'b0;
    commit_instr_i = '0;
    commit_ack_i = '0;
    boot_addr_i = '0;
    hart_id_i = '0;
    ex_i = '0;
    csr_op_i = ariane_pkg::ADD;
    csr_addr_i = '0;
    csr_wdata_i = '0;
    dirty_fp_state_i = 1'b0;
    csr_write_fflags_i = 1'b0;
    dirty_v_state_i = 1'b0;
    pc_i = '0;
    acc_fflags_ex_i = '0;
    acc_fflags_ex_valid_i = 1'b0;
    csr_hs_ld_st_inst_i = 1'b0;
    irq_i = '0;
    ipi_i = 1'b0;
    debug_req_i = 1'b0;
    perf_data_i = '0;

    repeat (4) @(posedge clk_i);
    rst_ni = 1'b1;
    repeat (2) @(posedge clk_i);

    csr_addr_i = riscv::CSR_PMPCFG1;
    csr_wdata_i = PMPCFG1_PATTERN;
    csr_op_i = ariane_pkg::CSR_WRITE;
    @(posedge clk_i);

    csr_op_i = ariane_pkg::ADD;
    csr_wdata_i = '0;
    @(posedge clk_i);

    csr_op_i = ariane_pkg::CSR_READ;
    #1;

    $display("PMPCFG1 csr_rdata_o = 0x%08x", csr_rdata_o);
    $display("PMPCFG1 pmpcfg_o[7:4] = 0x%08x", observed_pmpcfg1);
    if (observed_pmpcfg1 !== PMPCFG1_PATTERN) begin
      $fatal(1,
             "PMPCFG1 output mismatch: expected 0x%08x, got 0x%08x",
             PMPCFG1_PATTERN,
             observed_pmpcfg1);
    end

    $display("PMPCFG1 output matched expected value.");
    $finish;
  end
endmodule
EOF

cat > "$RUNNER" <<EOF
#!/bin/bash
set -euo pipefail

unset VERILATOR_ROOT
unset VERILATOR_BIN

rm -rf "$TB_DIR/build"

/tools/verilator/bin/verilator --binary --timing --sv -Wno-fatal -Wno-TIMESCALEMOD \\
  -j "\${NUM_JOBS:-4}" \\
  -I/home/cva6/core/include \\
  /home/cva6/core/include/config_pkg.sv \\
  /home/cva6/core/include/cv32a65x_config_pkg.sv \\
  /home/cva6/core/include/riscv_pkg.sv \\
  /home/cva6/core/include/ariane_pkg.sv \\
  /home/cva6/core/include/build_config_pkg.sv \\
  /home/cva6/core/csr_regfile.sv \\
  "$TB_SV" \\
  --top-module csr_regfile_pmpcfg1_tb \\
  -Mdir "$TB_DIR/build" \\
  -o csr_regfile_pmpcfg1_tb \\
  2>&1 | tee "$BUILD_LOG"

"$TB_DIR/build/csr_regfile_pmpcfg1_tb" 2>&1 | tee "$RUN_LOG"
EOF

chmod +x "$RUNNER"

set +e
timeout 1200 "$RUNNER"
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
