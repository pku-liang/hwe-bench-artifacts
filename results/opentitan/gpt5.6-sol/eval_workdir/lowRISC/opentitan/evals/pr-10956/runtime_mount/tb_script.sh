#!/bin/bash
cd /home/opentitan
set -uo pipefail

TEST_NAME=ibex_epmp_reset_values
TB_DIR=/home/opentitan/.tb_ibex_epmp_reset_values
COMPILE_LOG="$TB_DIR/compile.log"
RUN_LOG="$TB_DIR/run.log"

report_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/epmp_reset_tb.sv" <<'SV'
module epmp_reset_tb;
  import ibex_pkg::*;

  logic clk_i = 1'b0;
  logic rst_ni = 1'b0;

  pmp_cfg_t     csr_pmp_cfg   [16];
  logic [33:0]  csr_pmp_addr  [16];
  pmp_mseccfg_t csr_pmp_mseccfg;

  always #5 clk_i = ~clk_i;

  task automatic fail(input string msg);
    begin
      $display("CHECK_FAIL: %s", msg);
      $fatal(1);
    end
  endtask

  ibex_cs_registers #(
    .PMPEnable      (1'b1),
    .PMPGranularity (0),
    .PMPNumRegions  (16)
  ) dut (
    .clk_i                       (clk_i),
    .rst_ni                      (rst_ni),
    .hart_id_i                   (32'h0),
    .priv_mode_id_o              (),
    .priv_mode_lsu_o             (),
    .csr_mstatus_tw_o            (),
    .csr_mtvec_o                 (),
    .csr_mtvec_init_i            (1'b0),
    .boot_addr_i                 (32'h0),
    .csr_access_i                (1'b0),
    .csr_addr_i                  (ibex_pkg::csr_num_e'(12'h000)),
    .csr_wdata_i                 (32'h0),
    .csr_op_i                    (ibex_pkg::csr_op_e'(0)),
    .csr_op_en_i                 (1'b0),
    .csr_rdata_o                 (),
    .irq_software_i              (1'b0),
    .irq_timer_i                 (1'b0),
    .irq_external_i              (1'b0),
    .irq_fast_i                  (15'h0),
    .nmi_mode_i                  (1'b0),
    .irq_pending_o               (),
    .irqs_o                      (),
    .csr_mstatus_mie_o           (),
    .csr_mepc_o                  (),
    .csr_pmp_cfg_o               (csr_pmp_cfg),
    .csr_pmp_addr_o              (csr_pmp_addr),
    .csr_pmp_mseccfg_o           (csr_pmp_mseccfg),
    .debug_mode_i                (1'b0),
    .debug_cause_i               (ibex_pkg::dbg_cause_e'(0)),
    .debug_csr_save_i            (1'b0),
    .csr_depc_o                  (),
    .debug_single_step_o         (),
    .debug_ebreakm_o             (),
    .debug_ebreaku_o             (),
    .trigger_match_o             (),
    .pc_if_i                     (32'h0),
    .pc_id_i                     (32'h0),
    .pc_wb_i                     (32'h0),
    .data_ind_timing_o           (),
    .dummy_instr_en_o            (),
    .dummy_instr_mask_o          (),
    .dummy_instr_seed_en_o       (),
    .dummy_instr_seed_o          (),
    .icache_enable_o             (),
    .csr_shadow_err_o            (),
    .csr_save_if_i               (1'b0),
    .csr_save_id_i               (1'b0),
    .csr_save_wb_i               (1'b0),
    .csr_restore_mret_i          (1'b0),
    .csr_restore_dret_i          (1'b0),
    .csr_save_cause_i            (1'b0),
    .csr_mcause_i                (ibex_pkg::exc_cause_e'(0)),
    .csr_mtval_i                 (32'h0),
    .illegal_csr_insn_o          (),
    .double_fault_seen_o         (),
    .instr_ret_i                 (1'b0),
    .instr_ret_compressed_i      (1'b0),
    .instr_ret_spec_i            (1'b0),
    .instr_ret_compressed_spec_i (1'b0),
    .iside_wait_i                (1'b0),
    .jump_i                      (1'b0),
    .branch_i                    (1'b0),
    .branch_taken_i              (1'b0),
    .mem_load_i                  (1'b0),
    .mem_store_i                 (1'b0),
    .dside_wait_i                (1'b0),
    .mul_wait_i                  (1'b0),
    .div_wait_i                  (1'b0)
  );

  initial begin
    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;
    @(posedge clk_i);
    #1;

    if ({csr_pmp_cfg[2].lock, csr_pmp_cfg[2].mode, csr_pmp_cfg[2].exec,
         csr_pmp_cfg[2].write, csr_pmp_cfg[2].read} !==
        {1'b1, PMP_MODE_NAPOT, 1'b1, 1'b0, 1'b1}) begin
      fail($sformatf("region2 cfg mismatch: got lock=%0b mode=%0b xwr=%0b%0b%0b",
                     csr_pmp_cfg[2].lock, csr_pmp_cfg[2].mode,
                     csr_pmp_cfg[2].exec, csr_pmp_cfg[2].write, csr_pmp_cfg[2].read));
    end

    if (csr_pmp_addr[2] !== 34'h00008ffc) begin
      fail($sformatf("region2 addr mismatch: got %h", csr_pmp_addr[2]));
    end

    if (csr_pmp_addr[10] !== 34'h40000000) begin
      fail($sformatf("region10 addr mismatch: got %h", csr_pmp_addr[10]));
    end

    if ({csr_pmp_cfg[11].lock, csr_pmp_cfg[11].mode, csr_pmp_cfg[11].exec,
         csr_pmp_cfg[11].write, csr_pmp_cfg[11].read} !==
        {1'b0, PMP_MODE_TOR, 1'b0, 1'b1, 1'b1}) begin
      fail($sformatf("region11 cfg mismatch: got lock=%0b mode=%0b xwr=%0b%0b%0b",
                     csr_pmp_cfg[11].lock, csr_pmp_cfg[11].mode,
                     csr_pmp_cfg[11].exec, csr_pmp_cfg[11].write, csr_pmp_cfg[11].read));
    end

    if (csr_pmp_addr[11] !== 34'h42010000) begin
      fail($sformatf("region11 addr mismatch: got %h", csr_pmp_addr[11]));
    end

    if ({csr_pmp_mseccfg.rlb, csr_pmp_mseccfg.mmwp, csr_pmp_mseccfg.mml} !== 3'b110) begin
      fail($sformatf("mseccfg mismatch: got rlb=%0b mmwp=%0b mml=%0b",
                     csr_pmp_mseccfg.rlb, csr_pmp_mseccfg.mmwp, csr_pmp_mseccfg.mml));
    end

    $display("RUNTIME_CHECK_PASSED");
    $finish;
  end
endmodule
SV

cat > "$TB_DIR/files.f" <<'EOF'
+incdir+/home/opentitan/hw/ip/prim/rtl
+incdir+/home/opentitan/hw/vendor/lowrisc_ibex/rtl
+incdir+/home/opentitan/hw/ip/rv_core_ibex/rtl
/home/opentitan/hw/vendor/lowrisc_ibex/rtl/ibex_pkg.sv
/home/opentitan/hw/vendor/lowrisc_ibex/rtl/ibex_csr.sv
/home/opentitan/hw/vendor/lowrisc_ibex/rtl/ibex_counter.sv
/home/opentitan/hw/vendor/lowrisc_ibex/rtl/ibex_cs_registers.sv
/home/opentitan/.tb_ibex_epmp_reset_values/epmp_reset_tb.sv
EOF

# Work around the VCS wrapper's host-kernel detection on this image.
export VCS_ARCH_OVERRIDE=linux
vcs -full64 -sverilog -timescale=1ns/1ps -assert svaext +define+IBEX_CUSTOM_PMP_RESET_VALUES \
  -Mdir="$TB_DIR/csrc" -f "$TB_DIR/files.f" -o "$TB_DIR/simv" -l "$COMPILE_LOG"
compile_rc=$?
if [ $compile_rc -ne 0 ]; then
  tail -n 200 "$COMPILE_LOG"
  report_result FAIL
  exit $compile_rc
fi

"$TB_DIR/simv" | tee "$RUN_LOG"
run_rc=${PIPESTATUS[0]}
# VCS can still exit 0 after $fatal in this flow, so require an explicit
# success marker from the testbench before reporting PASS.
if [ $run_rc -eq 0 ] && grep -q "RUNTIME_CHECK_PASSED" "$RUN_LOG"; then
  report_result PASS
  exit 0
fi

tail -n 200 "$RUN_LOG"
report_result FAIL
exit 1
