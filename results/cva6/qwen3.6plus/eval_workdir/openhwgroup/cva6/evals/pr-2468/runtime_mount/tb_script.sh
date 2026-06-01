#!/bin/bash
set -euo pipefail

cd /home/cva6 || exit 1

TB_DIR=/home/cva6/.tb_mcountinhibit
TOOLS_DIR=/home/cva6/.tb_tools/verilator
BUILD_LOG="$TB_DIR/build.log"
RUN_LOG="$TB_DIR/run.log"

rm -rf "$TB_DIR/obj_dir"
mkdir -p "$TB_DIR" "$TOOLS_DIR/bin"

cat > "$TB_DIR/tb_csr_regfile_mcountinhibit.sv" <<'EOF'
`include "rvfi_types.svh"

module tb_csr_regfile_mcountinhibit (
    input logic clk_i,
    input logic rst_ni,
    input logic do_read_i,
    input logic do_write_i,
    input logic [31:0] write_data_i,
    output logic exception_valid_o,
    output logic [31:0] read_data_o
);

  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(
      cva6_config_pkg::cva6_cfg
  );

  localparam type rvfi_probes_csr_t = `RVFI_PROBES_CSR_T(CVA6Cfg);

  localparam type branchpredict_sbe_t = struct packed {
    ariane_pkg::cf_t         cf;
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
    ariane_pkg::fu_t fu;
    ariane_pkg::fu_op op;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rs1;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rs2;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rd;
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

  ariane_pkg::fu_op csr_op;
  logic [CVA6Cfg.XLEN-1:0] csr_rdata;
  exception_t csr_exception;
  logic [11:0] csr_addr;

  always_comb begin
    if (do_write_i) begin
      csr_op = ariane_pkg::CSR_WRITE;
    end else if (do_read_i) begin
      csr_op = ariane_pkg::CSR_READ;
    end else begin
      csr_op = ariane_pkg::ADD;
    end
  end

  assign csr_addr = riscv::CSR_MCOUNTINHIBIT;
  assign exception_valid_o = csr_exception.valid;
  assign read_data_o = csr_rdata;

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
      .commit_instr_i('0),
      .commit_ack_i('0),
      .boot_addr_i('0),
      .hart_id_i('0),
      .ex_i('0),
      .csr_op_i(csr_op),
      .csr_addr_i(csr_addr),
      .csr_wdata_i(write_data_i),
      .csr_rdata_o(csr_rdata),
      .dirty_fp_state_i(1'b0),
      .csr_write_fflags_i(1'b0),
      .dirty_v_state_i(1'b0),
      .pc_i('0),
      .csr_exception_o(csr_exception),
      .epc_o(),
      .eret_o(),
      .trap_vector_base_o(),
      .priv_lvl_o(),
      .v_o(),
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

endmodule
EOF

cat > "$TB_DIR/tb_csr_regfile_mcountinhibit.cpp" <<'EOF'
#include "Vtb_csr_regfile_mcountinhibit.h"
#include "verilated.h"

#include <cstdlib>
#include <iostream>
#include <string>

namespace {

void eval_once(Vtb_csr_regfile_mcountinhibit* top) {
  top->eval();
  if (Verilated::gotFinish()) {
    std::cerr << "Simulation finished unexpectedly" << std::endl;
    std::exit(1);
  }
}

void tick(Vtb_csr_regfile_mcountinhibit* top) {
  top->clk_i = 0;
  eval_once(top);
  top->clk_i = 1;
  eval_once(top);
}

bool expect(bool condition, const std::string& message) {
  if (!condition) {
    std::cerr << message << std::endl;
    return false;
  }
  return true;
}

}  // namespace

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);

  Vtb_csr_regfile_mcountinhibit top;
  top.clk_i = 0;
  top.rst_ni = 0;
  top.do_read_i = 0;
  top.do_write_i = 0;
  top.write_data_i = 0;
  eval_once(&top);

  tick(&top);
  tick(&top);

  top.rst_ni = 1;
  eval_once(&top);
  tick(&top);

  top.do_read_i = 1;
  top.do_write_i = 0;
  top.write_data_i = 0;
  eval_once(&top);

  if (!expect(top.exception_valid_o == 0, "read of mcountinhibit raised an exception")) {
    return 1;
  }
  if (!expect(top.read_data_o == 0, "read of mcountinhibit did not return zero")) {
    return 1;
  }

  top.do_read_i = 0;
  top.do_write_i = 1;
  top.write_data_i = 0xFFFFFFFFu;
  eval_once(&top);

  if (!expect(top.exception_valid_o == 0, "write to mcountinhibit raised an exception")) {
    return 1;
  }

  tick(&top);

  top.do_read_i = 1;
  top.do_write_i = 0;
  top.write_data_i = 0;
  eval_once(&top);

  if (!expect(top.exception_valid_o == 0, "read-after-write of mcountinhibit raised an exception")) {
    return 1;
  }
  if (!expect(top.read_data_o == 0, "mcountinhibit is not read-only zero after write")) {
    return 1;
  }

  return 0;
}
EOF

if [ ! -x /tools/verilator/bin/verilator ]; then
  echo "Missing Verilator at /tools/verilator/bin/verilator" >"$BUILD_LOG"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: mcountinhibit_read_only_zero ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi

rm -f "$TOOLS_DIR/bin/verilator" \
      "$TOOLS_DIR/bin/verilator_bin" \
      "$TOOLS_DIR/bin/verilator_bin_dbg" \
      "$TOOLS_DIR/bin/verilator_includer" \
      "$TOOLS_DIR/include"
ln -s /tools/verilator/bin/verilator "$TOOLS_DIR/bin/verilator"
ln -s /tools/verilator/bin/verilator_bin "$TOOLS_DIR/bin/verilator_bin"
if [ -x /tools/verilator/bin/verilator_bin_dbg ]; then
  ln -s /tools/verilator/bin/verilator_bin_dbg "$TOOLS_DIR/bin/verilator_bin_dbg"
fi
ln -s /tools/verilator/share/verilator/bin/verilator_includer "$TOOLS_DIR/bin/verilator_includer"
ln -s /tools/verilator/include "$TOOLS_DIR/include"

export VERILATOR_INSTALL_DIR="$TOOLS_DIR"
export VERILATOR_ROOT="$TOOLS_DIR"
unset VERILATOR_BIN
export PATH="$VERILATOR_ROOT/bin:$PATH"
export CVA6_REPO_DIR=/home/cva6
export HPDCACHE_DIR=/home/cva6/core/cache_subsystem/hpdcache
export TARGET_CFG=cv32a65x

set +e
verilator --no-timing -Wall -Wno-fatal -Wno-style -Wno-UNUSED -Wno-UNOPTFLAT -Wno-BLKANDNBLK -Wno-PINCONNECTEMPTY -Wno-DECLFILENAME \
  -f /home/cva6/core/Flist.cva6 \
  /home/cva6/.tb_mcountinhibit/tb_csr_regfile_mcountinhibit.sv \
  --top-module tb_csr_regfile_mcountinhibit \
  --cc --exe /home/cva6/.tb_mcountinhibit/tb_csr_regfile_mcountinhibit.cpp \
  --Mdir /home/cva6/.tb_mcountinhibit/obj_dir --build \
  >"$BUILD_LOG" 2>&1
build_rc=$?

if [ "$build_rc" -eq 0 ]; then
  /home/cva6/.tb_mcountinhibit/obj_dir/Vtb_csr_regfile_mcountinhibit >"$RUN_LOG" 2>&1
  rc=$?
else
  rc=$build_rc
fi
set -e

cat "$BUILD_LOG"
if [ -f "$RUN_LOG" ]; then
  cat "$RUN_LOG"
fi

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: mcountinhibit_read_only_zero ... PASS"
else
  echo "TEST: mcountinhibit_read_only_zero ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
