#!/bin/bash
cd /home/cva6 || exit 1

TEST_NAME="vu_sstatus_virtual_instruction"
TB_DIR="/home/cva6/.tb_${TEST_NAME}"
TB_SV="$TB_DIR/tb.sv"
TB_CPP="$TB_DIR/tb.cpp"
RUNNER="$TB_DIR/run_inner.sh"
BUILD_LOG="$TB_DIR/build.log"

mkdir -p "$TB_DIR"

cat > "$TB_SV" <<'EOF'
`include "rvfi_types.svh"

module tb (
  input  logic clk_i,
  input  logic rst_ni,
  input  logic [2:0] phase_i,
  output logic exception_valid_o,
  output logic [63:0] exception_cause_o,
  output logic [1:0] priv_lvl_o_dbg,
  output logic v_o_dbg
);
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
  };

  localparam type irq_ctrl_t = struct packed {
    logic [CVA6Cfg.XLEN-1:0] mie;
    logic [CVA6Cfg.XLEN-1:0] mip;
    logic [CVA6Cfg.XLEN-1:0] mideleg;
    logic [CVA6Cfg.XLEN-1:0] hideleg;
    logic sie;
    logic global_enable;
  };

  localparam type rvfi_probes_csr_t = `RVFI_PROBES_CSR_T(CVA6Cfg);

  localparam logic [63:0] MSTATUS_MPV = 64'h0000_0080_0000_0000;

  scoreboard_entry_t [CVA6Cfg.NrCommitPorts-1:0] commit_instr_i;
  logic [CVA6Cfg.NrCommitPorts-1:0] commit_ack_i;
  exception_t ex_i;
  fu_op csr_op_i;
  logic [11:0] csr_addr_i;
  logic [CVA6Cfg.XLEN-1:0] csr_wdata_i;
  exception_t csr_exception_o;
  riscv::priv_lvl_t priv_lvl_o;
  logic v_o;

  always_comb begin
    commit_instr_i = '0;
    commit_ack_i = '0;
    ex_i = '0;
    csr_op_i = ADD;
    csr_addr_i = '0;
    csr_wdata_i = '0;

    unique case (phase_i)
      3'd1: begin
        csr_op_i = CSR_WRITE;
        csr_addr_i = riscv::CSR_MSTATUS;
        csr_wdata_i = MSTATUS_MPV;
      end
      3'd2: begin
        csr_op_i = MRET;
      end
      3'd3: begin
        csr_op_i = CSR_READ;
        csr_addr_i = riscv::CSR_SSTATUS;
      end
      default: begin
      end
    endcase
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
    .time_irq_i(1'b0),
    .flush_o(),
    .halt_csr_o(),
    .commit_instr_i(commit_instr_i),
    .commit_ack_i(commit_ack_i),
    .boot_addr_i(64'h8000_0000),
    .hart_id_i('0),
    .ex_i(ex_i),
    .csr_op_i(csr_op_i),
    .csr_addr_i(csr_addr_i),
    .csr_wdata_i(csr_wdata_i),
    .csr_rdata_o(),
    .dirty_fp_state_i(1'b0),
    .csr_write_fflags_i(1'b0),
    .dirty_v_state_i(1'b0),
    .pc_i('0),
    .csr_exception_o(csr_exception_o),
    .epc_o(),
    .eret_o(),
    .trap_vector_base_o(),
    .priv_lvl_o(priv_lvl_o),
    .v_o(v_o),
    .acc_fflags_ex_i('0),
    .acc_fflags_ex_valid_i(1'b0),
    .fs_o(),
    .vfs_o(),
    .fflags_o(),
    .frm_o(),
    .fprec_o(),
    .vs_o(),
    .irq_ctrl_o(),
    .en_translation_o(),
    .en_g_translation_o(),
    .en_ld_st_translation_o(),
    .en_ld_st_g_translation_o(),
    .ld_st_priv_lvl_o(),
    .ld_st_v_o(),
    .csr_hs_ld_st_inst_i(1'b0),
    .sum_o(),
    .vs_sum_o(),
    .mxr_o(),
    .vmxr_o(),
    .satp_ppn_o(),
    .asid_o(),
    .vsatp_ppn_o(),
    .vs_asid_o(),
    .hgatp_ppn_o(),
    .vmid_o(),
    .irq_i('0),
    .ipi_i(1'b0),
    .debug_req_i(1'b0),
    .set_debug_pc_o(),
    .tvm_o(),
    .tw_o(),
    .vtw_o(),
    .tsr_o(),
    .hu_o(),
    .debug_mode_o(),
    .single_step_o(),
    .icache_en_o(),
    .dcache_en_o(),
    .acc_cons_en_o(),
    .perf_addr_o(),
    .perf_data_o(),
    .perf_data_i('0),
    .perf_we_o(),
    .pmpcfg_o(),
    .pmpaddr_o(),
    .mcountinhibit_o(),
    .rvfi_csr_o()
  );

  assign exception_valid_o = csr_exception_o.valid;
  assign exception_cause_o = csr_exception_o.cause;
  assign priv_lvl_o_dbg = priv_lvl_o;
  assign v_o_dbg = v_o;
endmodule
EOF

cat > "$TB_CPP" <<'EOF'
#include <cstdint>
#include <cstdio>
#include "Vtb.h"
#include "verilated.h"

static void tick(Vtb* top) {
  top->clk_i = 0;
  top->eval();
  top->clk_i = 1;
  top->eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  auto* top = new Vtb;

  top->clk_i = 0;
  top->rst_ni = 0;
  top->phase_i = 0;
  top->eval();
  tick(top);
  tick(top);

  top->rst_ni = 1;
  top->phase_i = 1;
  tick(top);

  top->phase_i = 2;
  tick(top);

  top->phase_i = 3;
  top->clk_i = 0;
  top->eval();

  bool ok = top->exception_valid_o && (top->exception_cause_o == 22);
  if (!ok) {
    std::fprintf(stderr, "valid=%d cause=%llu priv=%u v=%d\n",
                 top->exception_valid_o,
                 static_cast<unsigned long long>(top->exception_cause_o),
                 static_cast<unsigned>(top->priv_lvl_o_dbg),
                 top->v_o_dbg);
  }

  delete top;
  return ok ? 0 : 1;
}
EOF

cat > "$RUNNER" <<EOF
#!/bin/bash
set -euo pipefail
cd /home/cva6
verilator_cmd="\$(command -v verilator)"
if [ -n "\$verilator_cmd" ]; then
  export VERILATOR_ROOT="\$(dirname "\$(dirname "\$verilator_cmd")")"
fi
unset VERILATOR_BIN
verilator \
  -sv --cc --exe --build --top-module tb -j 4 -Wno-fatal \
  -I/home/cva6/core/include \
  /home/cva6/core/include/config_pkg.sv \
  /home/cva6/core/include/cv64a6_imafdch_sv39_config_pkg.sv \
  /home/cva6/core/include/build_config_pkg.sv \
  /home/cva6/core/include/riscv_pkg.sv \
  /home/cva6/core/include/ariane_pkg.sv \
  /home/cva6/core/csr_regfile.sv \
  "$TB_SV" "$TB_CPP" \
  > "$BUILD_LOG" 2>&1
/home/cva6/obj_dir/Vtb
EOF
chmod +x "$RUNNER"

set +e
timeout 1200 bash "$RUNNER"
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
