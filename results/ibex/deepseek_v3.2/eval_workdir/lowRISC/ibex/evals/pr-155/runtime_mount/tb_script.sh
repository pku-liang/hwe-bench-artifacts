#!/bin/bash
cd /home/ibex
set -uo pipefail

TEST_NAME="rvfi_retire_alignment"
TB_DIR="/home/ibex/.tb_${TEST_NAME}"

report_and_exit() {
  local status="$1"
  local rc="$2"

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
  exit "$rc"
}

rm -rf "$TB_DIR" obj_dir
mkdir -p "$TB_DIR"

cat > "$TB_DIR/rvfi_repro_tb.sv" <<'EOF'
module rvfi_repro_tb (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        test_en,
  input  logic [3:0]  core_id,
  input  logic [5:0]  cluster_id,
  input  logic [31:0] boot_addr,
  output logic        instr_req,
  input  logic        instr_gnt,
  input  logic        instr_rvalid,
  output logic [31:0] instr_addr,
  input  logic [31:0] instr_rdata,
  output logic        data_req,
  input  logic        data_gnt,
  input  logic        data_rvalid,
  output logic        data_we,
  output logic [3:0]  data_be,
  output logic [31:0] data_addr,
  output logic [31:0] data_wdata,
  input  logic [31:0] data_rdata,
  input  logic        data_err,
  input  logic        irq,
  input  logic [4:0]  irq_id,
  output logic        irq_ack,
  output logic [4:0]  irq_id_o,
  input  logic        debug_req,
  output logic        rvfi_valid,
  output logic [63:0] rvfi_order,
  output logic [31:0] rvfi_insn,
  output logic        rvfi_trap,
  output logic        rvfi_halt,
  output logic        rvfi_intr,
  output logic [1:0]  rvfi_mode,
  output logic [4:0]  rvfi_rs1_addr,
  output logic [4:0]  rvfi_rs2_addr,
  output logic [31:0] rvfi_rs1_rdata,
  output logic [31:0] rvfi_rs2_rdata,
  output logic [4:0]  rvfi_rd_addr,
  output logic [31:0] rvfi_rd_wdata,
  output logic [31:0] rvfi_pc_rdata,
  output logic [31:0] rvfi_pc_wdata,
  output logic [31:0] rvfi_mem_addr,
  output logic [3:0]  rvfi_mem_rmask,
  output logic [3:0]  rvfi_mem_wmask,
  output logic [31:0] rvfi_mem_rdata,
  output logic [31:0] rvfi_mem_wdata,
  input  logic        fetch_enable
);

  ibex_core_tracer dut (
    .clk_i          (clk),
    .rst_ni         (rst_n),
    .test_en_i      (test_en),
    .core_id_i      (core_id),
    .cluster_id_i   (cluster_id),
    .boot_addr_i    (boot_addr),
    .instr_req_o    (instr_req),
    .instr_gnt_i    (instr_gnt),
    .instr_rvalid_i (instr_rvalid),
    .instr_addr_o   (instr_addr),
    .instr_rdata_i  (instr_rdata),
    .data_req_o     (data_req),
    .data_gnt_i     (data_gnt),
    .data_rvalid_i  (data_rvalid),
    .data_we_o      (data_we),
    .data_be_o      (data_be),
    .data_addr_o    (data_addr),
    .data_wdata_o   (data_wdata),
    .data_rdata_i   (data_rdata),
    .data_err_i     (data_err),
    .irq_i          (irq),
    .irq_id_i       (irq_id),
    .irq_ack_o      (irq_ack),
    .irq_id_o       (irq_id_o),
    .debug_req_i    (debug_req),
    .rvfi_valid     (rvfi_valid),
    .rvfi_order     (rvfi_order),
    .rvfi_insn      (rvfi_insn),
    .rvfi_trap      (rvfi_trap),
    .rvfi_halt      (rvfi_halt),
    .rvfi_intr      (rvfi_intr),
    .rvfi_mode      (rvfi_mode),
    .rvfi_rs1_addr  (rvfi_rs1_addr),
    .rvfi_rs2_addr  (rvfi_rs2_addr),
    .rvfi_rs1_rdata (rvfi_rs1_rdata),
    .rvfi_rs2_rdata (rvfi_rs2_rdata),
    .rvfi_rd_addr   (rvfi_rd_addr),
    .rvfi_rd_wdata  (rvfi_rd_wdata),
    .rvfi_pc_rdata  (rvfi_pc_rdata),
    .rvfi_pc_wdata  (rvfi_pc_wdata),
    .rvfi_mem_addr  (rvfi_mem_addr),
    .rvfi_mem_rmask (rvfi_mem_rmask),
    .rvfi_mem_wmask (rvfi_mem_wmask),
    .rvfi_mem_rdata (rvfi_mem_rdata),
    .rvfi_mem_wdata (rvfi_mem_wdata),
    .fetch_enable_i (fetch_enable)
  );
endmodule
EOF

cat > "$TB_DIR/rvfi_repro_main.cpp" <<'EOF'
#include "Vrvfi_repro_tb.h"
#include "verilated.h"

#include <array>
#include <cstdint>
#include <cstdio>

static vluint64_t main_time = 0;

double sc_time_stamp() {
  return static_cast<double>(main_time);
}

struct InstrBeat {
  uint32_t instr_rdata;
  int instr_gnt;
  int instr_rvalid;
};

struct ExpectedRetire {
  uint64_t order;
  uint32_t pc_rdata;
  uint32_t pc_wdata;
  uint32_t insn;
};

static constexpr std::array<InstrBeat, 12> kStimulus = {{
    {0x81868106U, 1, 0},
    {0x81868106U, 0, 1},
    {0x81868106U, 0, 0},
    {0x00400113U, 1, 0},
    {0x00400113U, 0, 1},
    {0x00400113U, 0, 0},
    {0xff810113U, 1, 0},
    {0xff810113U, 0, 1},
    {0xff810113U, 0, 0},
    {0x4000006fU, 1, 0},
    {0x4000006fU, 0, 1},
    {0x4000006fU, 0, 0},
}};

static constexpr std::array<ExpectedRetire, 4> kExpected = {{
    {0ULL, 0x00000080U, 0x00000082U, 0x00008106U},
    {1ULL, 0x00000082U, 0x00000084U, 0x00008186U},
    {2ULL, 0x00000084U, 0x00000088U, 0x00400113U},
    {3ULL, 0x00000088U, 0x0000008cU, 0xff810113U},
}};

static void tick(Vrvfi_repro_tb& top) {
  top.clk = 0;
  top.eval();
  ++main_time;

  top.clk = 1;
  top.eval();
  ++main_time;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);

  Vrvfi_repro_tb top;
  top.clk = 0;
  top.rst_n = 0;
  top.test_en = 0;
  top.core_id = 0;
  top.cluster_id = 0;
  top.boot_addr = 0;
  top.instr_gnt = 0;
  top.instr_rvalid = 0;
  top.instr_rdata = 0x00000013U;
  top.data_gnt = 1;
  top.data_rvalid = 1;
  top.data_rdata = 0;
  top.data_err = 0;
  top.irq = 0;
  top.irq_id = 0;
  top.debug_req = 0;
  top.fetch_enable = 1;

  size_t matched = 0;

  for (int cycle = 0; cycle < 80 && !Verilated::gotFinish(); ++cycle) {
    if (cycle >= 16 && cycle - 16 < static_cast<int>(kStimulus.size())) {
      const auto& beat = kStimulus[cycle - 16];
      top.instr_rdata = beat.instr_rdata;
      top.instr_gnt = beat.instr_gnt;
      top.instr_rvalid = beat.instr_rvalid;
    } else {
      top.instr_gnt = 0;
      top.instr_rvalid = 0;
    }

    top.rst_n = cycle >= 12;
    tick(top);

    if (!top.rvfi_valid) {
      continue;
    }

    if (matched >= kExpected.size()) {
      std::printf("SIM_FAIL extra_retire order=%llu pc=%08x insn=%08x\n",
                  static_cast<unsigned long long>(top.rvfi_order),
                  top.rvfi_pc_rdata,
                  top.rvfi_insn);
      top.final();
      return 1;
    }

    const auto& expected = kExpected[matched];
    std::printf("RVFI retire[%zu] order=%llu pc=%08x->%08x insn=%08x\n",
                matched,
                static_cast<unsigned long long>(top.rvfi_order),
                top.rvfi_pc_rdata,
                top.rvfi_pc_wdata,
                top.rvfi_insn);

    if (top.rvfi_order != expected.order ||
        top.rvfi_pc_rdata != expected.pc_rdata ||
        top.rvfi_pc_wdata != expected.pc_wdata ||
        top.rvfi_insn != expected.insn) {
      std::printf(
          "SIM_FAIL mismatch idx=%zu got(order=%llu pc_r=%08x pc_w=%08x insn=%08x) expected(order=%llu pc_r=%08x pc_w=%08x insn=%08x)\n",
          matched,
          static_cast<unsigned long long>(top.rvfi_order),
          top.rvfi_pc_rdata,
          top.rvfi_pc_wdata,
          top.rvfi_insn,
          static_cast<unsigned long long>(expected.order),
          expected.pc_rdata,
          expected.pc_wdata,
          expected.insn);
      top.final();
      return 1;
    }

    ++matched;
    if (matched == kExpected.size()) {
      std::printf("SIM_PASS matched=%zu\n", matched);
      top.final();
      return 0;
    }
  }

  std::printf("SIM_FAIL matched=%zu expected=%zu\n", matched, kExpected.size());
  top.final();
  return 1;
}
EOF

verilator -sv --cc --exe --build -DRISCV_FORMAL -Wno-fatal -Wno-PINMISSING \
  --top-module rvfi_repro_tb \
  rtl/ibex_defines.sv \
  rtl/ibex_tracer_defines.sv \
  rtl/ibex_alu.sv \
  rtl/ibex_compressed_decoder.sv \
  rtl/ibex_controller.sv \
  rtl/ibex_cs_registers.sv \
  rtl/ibex_decoder.sv \
  rtl/ibex_ex_block.sv \
  rtl/ibex_fetch_fifo.sv \
  rtl/ibex_id_stage.sv \
  rtl/ibex_if_stage.sv \
  rtl/ibex_int_controller.sv \
  rtl/ibex_load_store_unit.sv \
  rtl/ibex_multdiv_fast.sv \
  rtl/ibex_multdiv_slow.sv \
  rtl/ibex_prefetch_buffer.sv \
  examples/sim/rtl/prim_clock_gating.sv \
  rtl/ibex_register_file_ff.sv \
  rtl/ibex_core.sv \
  rtl/ibex_core_tracer.sv \
  "$TB_DIR/rvfi_repro_tb.sv" \
  "$TB_DIR/rvfi_repro_main.cpp" \
  -o rvfi_repro_sim
build_rc=$?

if [ "$build_rc" -ne 0 ]; then
  report_and_exit "FAIL" "$build_rc"
fi

./obj_dir/rvfi_repro_sim
run_rc=$?

if [ "$run_rc" -eq 0 ]; then
  report_and_exit "PASS" 0
fi

report_and_exit "FAIL" "$run_rc"
