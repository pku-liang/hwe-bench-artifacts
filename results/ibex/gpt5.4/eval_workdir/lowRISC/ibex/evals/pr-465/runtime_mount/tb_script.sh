#!/bin/bash
cd /home/ibex
set +e

TEST_NAME="debug_entry_priv_mode"
TB_DIR="/home/ibex/.tb_${TEST_NAME}"
BUILD_DIR="${TB_DIR}/obj_dir"
TOP="tb_debug_priv"

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/${TOP}.sv" <<'EOF'
module tb_debug_priv (
  input  logic clk_i,
  input  logic rst_ni,
  output logic test_done_o,
  output logic test_pass_o
);
  localparam logic [31:0] BootAddr        = 32'h00000000;
  localparam logic [31:0] UserEntryAddr   = 32'h000000A0;
  localparam logic [31:0] DmHaltAddr      = 32'h00000100;
  localparam logic [31:0] DmExceptionAddr = 32'h00000180;

  logic        instr_req;
  logic        instr_gnt;
  logic        instr_rvalid;
  logic [31:0] instr_addr;
  logic [31:0] instr_rdata;
  logic        instr_err;

  logic        data_req;
  logic        data_gnt;
  logic        data_rvalid;
  logic        data_we;
  logic [3:0]  data_be;
  logic [31:0] data_addr;
  logic [31:0] data_wdata;
  logic [31:0] data_rdata;
  logic        data_err;

  logic        debug_req;
  logic        core_sleep;

  logic [31:0] imem [0:127];

  integer idx;
  integer cycle_count;
  logic   saw_u_mode;

  initial begin
    for (idx = 0; idx < 128; idx = idx + 1) begin
      imem[idx] = 32'h00000013;
    end

    // Boot in M-mode, set mepc to UserEntryAddr, clear mstatus.mpp, then execute mret.
    imem[32'h80 >> 2] = 32'h0a000093; // addi x1, x0, 0x0a0
    imem[32'h84 >> 2] = 32'h34109073; // csrw mepc, x1
    imem[32'h88 >> 2] = 32'h30001073; // csrw mstatus, x0
    imem[32'h8c >> 2] = 32'h30200073; // mret

    // Stay in U-mode until the testbench raises debug_req.
    imem[UserEntryAddr >> 2]         = 32'h00000013; // nop
    imem[(UserEntryAddr + 32'd4) >> 2] = 32'h0000006f; // jal x0, 0

    // Remain in debug ROM so the privilege mode can be observed after entry.
    imem[DmHaltAddr >> 2]            = 32'h0000006f; // jal x0, 0
    imem[DmExceptionAddr >> 2]       = 32'h0000006f; // jal x0, 0

    test_done_o = 1'b0;
    test_pass_o = 1'b0;
    debug_req   = 1'b0;
    cycle_count = 0;
    saw_u_mode  = 1'b0;
  end

  assign instr_gnt = instr_req;
  assign data_gnt  = data_req;

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      instr_rvalid <= 1'b0;
      instr_rdata  <= 32'h00000013;
      instr_err    <= 1'b0;
      data_rvalid  <= 1'b0;
      data_rdata   <= 32'h00000000;
      data_err     <= 1'b0;
    end else begin
      instr_rvalid <= instr_req;
      instr_err    <= 1'b0;
      if (instr_req && (instr_addr[31:9] == '0)) begin
        instr_rdata <= imem[instr_addr[8:2]];
      end else begin
        instr_rdata <= 32'h00000013;
      end

      data_rvalid <= data_req;
      data_rdata  <= 32'h00000000;
      data_err    <= 1'b0;
    end
  end

  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      test_done_o <= 1'b0;
      test_pass_o <= 1'b0;
      debug_req   <= 1'b0;
      cycle_count <= 0;
      saw_u_mode  <= 1'b0;
    end else if (!test_done_o) begin
      cycle_count <= cycle_count + 1;

      if (!saw_u_mode && (dut.cs_registers_i.priv_lvl_q == 2'b00)) begin
        saw_u_mode <= 1'b1;
        $display("TRACE: entered_u_mode cycle=%0d pc_id=0x%08x", cycle_count, dut.pc_id);
      end

      debug_req <= saw_u_mode && !dut.debug_mode;

      if (dut.debug_mode) begin
        $display("TRACE: debug_mode cycle=%0d priv_lvl_q=%0d dcsr_prv=%0d pc_if=0x%08x pc_id=0x%08x",
                 cycle_count,
                 dut.cs_registers_i.priv_lvl_q,
                 dut.cs_registers_i.dcsr_q.prv,
                 dut.pc_if,
                 dut.pc_id);
        if (dut.cs_registers_i.priv_lvl_q == 2'b11) begin
          test_pass_o <= 1'b1;
          $display("SIM_RESULT PASS priv_lvl_q=%0d dcsr_prv=%0d",
                   dut.cs_registers_i.priv_lvl_q,
                   dut.cs_registers_i.dcsr_q.prv);
        end else begin
          test_pass_o <= 1'b0;
          $display("SIM_RESULT FAIL priv_lvl_q=%0d dcsr_prv=%0d",
                   dut.cs_registers_i.priv_lvl_q,
                   dut.cs_registers_i.dcsr_q.prv);
        end
        test_done_o <= 1'b1;
      end else if (cycle_count > 400) begin
        test_done_o <= 1'b1;
        test_pass_o <= 1'b0;
        $display("SIM_RESULT FAIL timeout saw_u_mode=%0d priv_lvl_q=%0d debug_mode=%0d",
                 saw_u_mode,
                 dut.cs_registers_i.priv_lvl_q,
                 dut.debug_mode);
      end
    end
  end

  ibex_core #(
    .PMPEnable       (1'b0),
    .RV32M           (1'b0),
    .DmHaltAddr      (DmHaltAddr),
    .DmExceptionAddr (DmExceptionAddr)
  ) dut (
    .clk_i            (clk_i),
    .rst_ni           (rst_ni),
    .test_en_i        (1'b1),
    .hart_id_i        (32'h00000000),
    .boot_addr_i      (BootAddr),
    .instr_req_o      (instr_req),
    .instr_gnt_i      (instr_gnt),
    .instr_rvalid_i   (instr_rvalid),
    .instr_addr_o     (instr_addr),
    .instr_rdata_i    (instr_rdata),
    .instr_err_i      (instr_err),
    .data_req_o       (data_req),
    .data_gnt_i       (data_gnt),
    .data_rvalid_i    (data_rvalid),
    .data_we_o        (data_we),
    .data_be_o        (data_be),
    .data_addr_o      (data_addr),
    .data_wdata_o     (data_wdata),
    .data_rdata_i     (data_rdata),
    .data_err_i       (data_err),
    .irq_software_i   (1'b0),
    .irq_timer_i      (1'b0),
    .irq_external_i   (1'b0),
    .irq_fast_i       (15'b0),
    .irq_nm_i         (1'b0),
    .debug_req_i      (debug_req),
    .fetch_enable_i   (1'b1),
    .core_sleep_o     (core_sleep)
  );
endmodule
EOF

cat > "${TB_DIR}/${TOP}.cc" <<'EOF'
#include "Vtb_debug_priv.h"
#include "verilated.h"

double sc_time_stamp() {
  return 0;
}

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);

  Vtb_debug_priv top;
  vluint64_t tick = 0;

  top.clk_i = 0;
  top.rst_ni = 0;

  while (!Verilated::gotFinish()) {
    if (tick == 4) {
      top.rst_ni = 1;
    }

    top.clk_i = 0;
    top.eval();
    tick++;

    top.clk_i = 1;
    top.eval();
    tick++;

    if (top.test_done_o) {
      top.final();
      return top.test_pass_o ? 0 : 1;
    }

    if (tick > 5000) {
      VL_PRINTF("SIM_RESULT FAIL host_timeout tick=%llu\n",
                static_cast<unsigned long long>(tick));
      top.final();
      return 2;
    }
  }

  top.final();
  return 3;
}
EOF

timeout 1200s bash -lc "
  verilator -sv --cc --exe --build \
    --top-module ${TOP} \
    --Mdir '${BUILD_DIR}' \
    -Wno-fatal \
    '${TB_DIR}/${TOP}.sv' \
    '/home/ibex/shared/rtl/prim_clock_gating.sv' \
    '/home/ibex/rtl/ibex_pkg.sv' \
    '/home/ibex/rtl/ibex_alu.sv' \
    '/home/ibex/rtl/ibex_compressed_decoder.sv' \
    '/home/ibex/rtl/ibex_controller.sv' \
    '/home/ibex/rtl/ibex_cs_registers.sv' \
    '/home/ibex/rtl/ibex_decoder.sv' \
    '/home/ibex/rtl/ibex_ex_block.sv' \
    '/home/ibex/rtl/ibex_fetch_fifo.sv' \
    '/home/ibex/rtl/ibex_id_stage.sv' \
    '/home/ibex/rtl/ibex_if_stage.sv' \
    '/home/ibex/rtl/ibex_load_store_unit.sv' \
    '/home/ibex/rtl/ibex_multdiv_fast.sv' \
    '/home/ibex/rtl/ibex_multdiv_slow.sv' \
    '/home/ibex/rtl/ibex_prefetch_buffer.sv' \
    '/home/ibex/rtl/ibex_pmp.sv' \
    '/home/ibex/rtl/ibex_register_file_ff.sv' \
    '/home/ibex/rtl/ibex_core.sv' \
    '${TB_DIR}/${TOP}.cc' \
    && '${BUILD_DIR}/V${TOP}'
"
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
