#!/bin/bash
set -euo pipefail

cd /home/opentitan

TB_NAME="keymgr_async_fault_idle"
TB_DIR="/home/opentitan/.tb_${TB_NAME}"
COMPILE_LOG="${TB_DIR}/compile.log"
SIM_LOG="${TB_DIR}/sim.log"

python3 - <<'PY'
from pathlib import Path
import shutil

tb_dir = Path("/home/opentitan/.tb_keymgr_async_fault_idle")
if tb_dir.exists():
    shutil.rmtree(tb_dir)
tb_dir.mkdir(parents=True, exist_ok=True)
PY

cat > "${TB_DIR}/tb.sv" <<'EOF'
module tb;
  import keymgr_pkg::*;
  import otp_ctrl_pkg::*;

  logic clk_i;
  logic rst_ni;
  logic en_i;
  logic regfile_intg_err_i;
  logic shadowed_update_err_i;
  logic shadowed_storage_err_i;
  logic reseed_cnt_err_i;
  logic sideload_fsm_err_i;
  logic op_start_i;
  keymgr_ops_e op_i;
  logic [CdiWidth-1:0] op_cdi_sel_i;
  logic op_done_o;
  keymgr_op_status_e status_o;
  logic [ErrLastPos-1:0] error_o;
  logic [FaultLastPos-1:0] fault_o;
  logic data_en_o;
  logic data_valid_o;
  logic wipe_key_o;
  keymgr_working_state_e working_state_o;
  logic sw_binding_unlock_o;
  logic init_o;
  otp_keymgr_key_t root_key_i;
  prim_mubi_pkg::mubi4_t hw_sel_o;
  keymgr_stage_e stage_sel_o;
  logic invalid_stage_sel_o;
  logic [CdiWidth-1:0] cdi_sel_o;
  logic adv_en_o;
  logic id_en_o;
  logic gen_en_o;
  hw_key_req_t key_o;
  logic kmac_done_i;
  logic kmac_input_invalid_i;
  logic kmac_fsm_err_i;
  logic kmac_op_err_i;
  logic kmac_done_err_i;
  logic kmac_cmd_err_i;
  logic [Shares-1:0][KeyWidth-1:0] kmac_data_i;
  logic [Shares-1:0][RandWidth-1:0] entropy_i;
  logic prng_reseed_ack_i;
  logic prng_reseed_req_o;
  logic prng_en_o;

  keymgr_ctrl dut (
    .clk_i,
    .rst_ni,
    .en_i,
    .regfile_intg_err_i,
    .shadowed_update_err_i,
    .shadowed_storage_err_i,
    .reseed_cnt_err_i,
    .sideload_fsm_err_i,
    .op_start_i,
    .op_i,
    .op_cdi_sel_i,
    .op_done_o,
    .status_o,
    .error_o,
    .fault_o,
    .data_en_o,
    .data_valid_o,
    .wipe_key_o,
    .working_state_o,
    .sw_binding_unlock_o,
    .init_o,
    .root_key_i,
    .hw_sel_o,
    .stage_sel_o,
    .invalid_stage_sel_o,
    .cdi_sel_o,
    .adv_en_o,
    .id_en_o,
    .gen_en_o,
    .key_o,
    .kmac_done_i,
    .kmac_input_invalid_i,
    .kmac_fsm_err_i,
    .kmac_op_err_i,
    .kmac_done_err_i,
    .kmac_cmd_err_i,
    .kmac_data_i,
    .entropy_i,
    .prng_reseed_ack_i,
    .prng_reseed_req_o,
    .prng_en_o
  );

  always #5 clk_i = ~clk_i;

  task automatic wait_for_state(keymgr_working_state_e exp_state, int max_cycles);
    int cycles;
    for (cycles = 0; cycles < max_cycles; cycles++) begin
      if (working_state_o == exp_state) return;
      @(posedge clk_i);
    end
    $fatal(1, "Timeout waiting for state %0d, got %0d", exp_state, working_state_o);
  endtask

  initial begin
    clk_i = 0;
    rst_ni = 0;
    en_i = 1'b1;
    regfile_intg_err_i = 1'b0;
    shadowed_update_err_i = 1'b0;
    shadowed_storage_err_i = 1'b0;
    reseed_cnt_err_i = 1'b0;
    sideload_fsm_err_i = 1'b0;
    op_start_i = 1'b0;
    op_i = OpAdvance;
    op_cdi_sel_i = '0;
    root_key_i = OTP_KEYMGR_KEY_DEFAULT;
    kmac_done_i = 1'b0;
    kmac_input_invalid_i = 1'b0;
    kmac_fsm_err_i = 1'b0;
    kmac_op_err_i = 1'b0;
    kmac_done_err_i = 1'b0;
    kmac_cmd_err_i = 1'b0;
    kmac_data_i = '0;
    entropy_i = '0;
    entropy_i[0] = 'h123;
    entropy_i[1] = 'h456;
    prng_reseed_ack_i = 1'b1;

    repeat (5) @(posedge clk_i);
    rst_ni = 1'b1;
    repeat (2) @(posedge clk_i);

    op_start_i = 1'b1;
    @(posedge clk_i);
    op_start_i = 1'b0;

    wait_for_state(StInit, 100);
    @(posedge clk_i);

    regfile_intg_err_i = 1'b1;
    @(posedge clk_i);
    regfile_intg_err_i = 1'b0;

    wait_for_state(StInvalid, 5);

    if (!fault_o[FaultRegIntg]) begin
      $fatal(1, "The regfile integrity fault did not latch");
    end

    $display("TB_PASS");
    $finish;
  end
endmodule
EOF

cat > "${TB_DIR}/edn_pkg.sv" <<'EOF'
package edn_pkg;
  parameter int unsigned ENDPOINT_BUS_WIDTH = 32;
endpackage
EOF

cat > "${TB_DIR}/otp_ctrl_pkg.sv" <<'EOF'
package otp_ctrl_pkg;
  parameter int KeyMgrKeyWidth = 256;

  typedef struct packed {
    logic valid;
    logic [KeyMgrKeyWidth-1:0] key_share0;
    logic [KeyMgrKeyWidth-1:0] key_share1;
  } otp_keymgr_key_t;

  parameter otp_keymgr_key_t OTP_KEYMGR_KEY_DEFAULT = '{
    valid: 1'b1,
    key_share0: 256'hefb7ea7ee90093cf4affd9aaa2d6c0ec446cfdf5f2d5a0bfd7e2d93edc63a102,
    key_share1: 256'h56d24a00181de99e0f690b447a8dde2a1ffb8bc306707107aa6e2410f15cfc37
  };
endpackage
EOF

cat > "${TB_DIR}/prim_flop.sv" <<'EOF'
module prim_flop #(
  parameter int Width = 1,
  parameter logic [Width-1:0] ResetValue = '0
) (
  input clk_i,
  input rst_ni,
  input [Width-1:0] d_i,
  output logic [Width-1:0] q_o
);
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      q_o <= ResetValue;
    end else begin
      q_o <= d_i;
    end
  end
endmodule
EOF

cat > "${TB_DIR}/prim_buf.sv" <<'EOF'
module prim_buf #(
  parameter int Width = 1
) (
  input [Width-1:0] in_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in_i;
endmodule
EOF

cat > "${TB_DIR}/prim_sec_anchor_buf.sv" <<'EOF'
module prim_sec_anchor_buf #(
  parameter int Width = 1
) (
  input [Width-1:0] in_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in_i;
endmodule
EOF

cat > "${TB_DIR}/files.f" <<EOF
+incdir+${TB_DIR}
+incdir+/home/opentitan/hw/ip/prim/rtl
${TB_DIR}/edn_pkg.sv
/home/opentitan/hw/ip/prim/rtl/prim_util_pkg.sv
/home/opentitan/hw/ip/prim/rtl/prim_count_pkg.sv
/home/opentitan/hw/ip/prim/rtl/prim_mubi_pkg.sv
/home/opentitan/hw/ip/keymgr/rtl/keymgr_reg_pkg.sv
/home/opentitan/hw/ip/keymgr/rtl/keymgr_pkg.sv
${TB_DIR}/otp_ctrl_pkg.sv
${TB_DIR}/prim_flop.sv
${TB_DIR}/prim_buf.sv
${TB_DIR}/prim_sec_anchor_buf.sv
/home/opentitan/hw/ip/prim/rtl/prim_flop_2sync.sv
/home/opentitan/hw/ip/prim/rtl/prim_sparse_fsm_flop.sv
/home/opentitan/hw/ip/prim/rtl/prim_count.sv
/home/opentitan/hw/ip/prim/rtl/prim_mubi4_sender.sv
/home/opentitan/hw/ip/keymgr/rtl/keymgr_ctrl.sv
${TB_DIR}/tb.sv
EOF

cat > "${TB_DIR}/run.sh" <<EOF
#!/bin/bash
set -euo pipefail
cd /home/opentitan
vcs -full64 -sverilog -timescale=1ns/1ps +define+VERILATOR -top tb -f "${TB_DIR}/files.f" -o "${TB_DIR}/simv" -l "${COMPILE_LOG}"
"${TB_DIR}/simv" -l "${SIM_LOG}"
EOF
chmod +x "${TB_DIR}/run.sh"

set +e
timeout 1800s "${TB_DIR}/run.sh"
rc=$?
set -e

if [ "${rc}" -eq 0 ] && ! grep -q 'TB_PASS' "${SIM_LOG}"; then
  rc=1
fi

if [ "${rc}" -ne 0 ]; then
  tail -n 120 "${COMPILE_LOG}" || true
  tail -n 120 "${SIM_LOG}" || true
fi

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TB_NAME} ... PASS"
else
  echo "TEST: ${TB_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
