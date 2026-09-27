#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="alert_handler_fsm_glitch"
TB_ROOT="/home/opentitan/.tb_alert_handler_fsm_glitch"
mkdir -p "${TB_ROOT}"

finish_test() {
  local status="$1"
  local rc="$2"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
  exit "${rc}"
}

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Default prepare persists tool paths here.
  source /etc/opentitan_tools_path.sh || true
fi

cat > hw/ip/alert_handler/dv/env/seq_lib/alert_handler_fsm_glitch_vseq.sv <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class alert_handler_fsm_glitch_vseq extends alert_handler_base_vseq;
  `uvm_object_utils(alert_handler_fsm_glitch_vseq)

  `uvm_object_new

  localparam bit [TL_DW-1:0] ExpectedFsmError = 'h2;

  virtual task body();
    string glitch_path;
    uvm_hdl_data_t glitch_val;
    bit [TL_DW-1:0] csr_val;
    bit [NUM_ESCS-1:0] esc_seen;

    glitch_val = '0;
    esc_seen   = '0;

    alert_handler_init(.intr_en('0),
                       .alert_en('0),
                       .alert_class('0),
                       .loc_alert_en('1),
                       .loc_alert_class('0));
    csr_wr(.ptr(ral.classa_ctrl), .value('h3d));

    cfg.clk_rst_vif.wait_clks(5);

    if (uvm_hdl_check_path("tb.dut.gen_classes[0].u_esc_timer.state_raw_q")) begin
      glitch_path = "tb.dut.gen_classes[0].u_esc_timer.state_raw_q";
      glitch_val[9:0] = 10'h000;
    end else if (uvm_hdl_check_path("tb.dut.gen_classes[0].u_esc_timer.state_q")) begin
      glitch_path = "tb.dut.gen_classes[0].u_esc_timer.state_q";
      glitch_val[2:0] = 3'b010;
    end else if (uvm_hdl_check_path("tb.dut.gen_classes[0].i_esc_timer.state_q")) begin
      glitch_path = "tb.dut.gen_classes[0].i_esc_timer.state_q";
      glitch_val[2:0] = 3'b010;
    end else begin
      `uvm_fatal(`gfn, "Unable to locate alert_handler esc_timer state register")
    end

    `uvm_info(`gfn, $sformatf("Injecting illegal esc_timer state via %0s", glitch_path), UVM_LOW)
    `DV_CHECK_FATAL(uvm_hdl_force(glitch_path, glitch_val))
    cfg.clk_rst_vif.wait_clks(2);
    `DV_CHECK_FATAL(uvm_hdl_release(glitch_path))

    for (int cycle = 0; cycle < 10; cycle++) begin
      foreach (cfg.esc_device_cfg[i]) begin
        if (cfg.esc_device_cfg[i].vif.esc_tx.esc_p === 1'b1 &&
            cfg.esc_device_cfg[i].vif.esc_tx.esc_n === 1'b0) begin
          esc_seen[i] = 1'b1;
        end
      end
      if (&esc_seen) break;
      cfg.clk_rst_vif.wait_clks(1);
    end

    `DV_CHECK_EQ_FATAL(esc_seen, '1,
                       $sformatf("Expected all esc outputs high after glitch, saw %0b", esc_seen))

    csr_rd(.ptr(ral.classa_state), .value(csr_val));
    `DV_CHECK_EQ_FATAL(csr_val, ExpectedFsmError,
                       $sformatf("Expected classa_state=%0h after glitch, got %0h",
                                 ExpectedFsmError, csr_val))
  endtask
endclass
EOF

python - <<'PY'
from pathlib import Path

core = Path("hw/ip/alert_handler/dv/env/alert_handler_env.core")
core_text = core.read_text(encoding="utf-8")
core_line = "      - seq_lib/alert_handler_fsm_glitch_vseq.sv: {is_include_file: true}\n"
if core_line not in core_text:
    anchor = "      - seq_lib/alert_handler_stress_all_vseq.sv: {is_include_file: true}\n"
    core_text = core_text.replace(anchor, anchor + core_line)
    core.write_text(core_text, encoding="utf-8")

vseq = Path("hw/ip/alert_handler/dv/env/seq_lib/alert_handler_vseq_list.sv")
vseq_text = vseq.read_text(encoding="utf-8")
vseq_line = '`include "alert_handler_fsm_glitch_vseq.sv"\n'
if vseq_line not in vseq_text:
    vseq.write_text(vseq_text + vseq_line, encoding="utf-8")

cfg = Path("hw/ip/alert_handler/dv/alert_handler_generic_sim_cfg.hjson")
cfg_text = cfg.read_text(encoding="utf-8")
if "name: alert_handler_fsm_glitch" not in cfg_text:
    block = """
    {
      name: alert_handler_fsm_glitch
      uvm_test_seq: alert_handler_fsm_glitch_vseq
      run_opts: ["+en_scb=0"]
    }
"""
    anchor = """
    {
      name: alert_handler_stress_all
      run_opts: ["+test_timeout_ns=15_000_000_000"]
    }
"""
    cfg_text = cfg_text.replace(anchor, block + anchor)
    cfg.write_text(cfg_text, encoding="utf-8")

tb = Path("hw/ip/alert_handler/dv/tb/tb.sv")
tb_lines = []
for line in tb.read_text(encoding="utf-8").splitlines():
    if "force dut.i_ping_timer.wait_cyc_mask_i" in line or "force dut.u_ping_timer.wait_cyc_mask_i" in line:
        tb_lines.append('    if (reduce_ping_timer_wait_cycles) `uvm_info("tb", "reduce_ping_timer_wait_cycles ignored", UVM_LOW)')
    else:
        tb_lines.append(line)
tb.write_text("\n".join(tb_lines) + "\n", encoding="utf-8")

utils = Path("util/dvsim/utils.py")
utils_text = utils.read_text(encoding="utf-8")
needle = "                          cssutils_logging_level=log.ERROR)"
replacement = "                          cssutils_logging_level=log.ERROR,\n                          allow_loading_external_files=True)"
if "allow_loading_external_files=True" not in utils_text:
    utils_text = utils_text.replace(needle, replacement)
    utils.write_text(utils_text, encoding="utf-8")
PY

set +e
timeout 1500s python util/dvsim/dvsim.py \
  hw/ip/alert_handler/dv/alert_handler_generic_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --purge \
  --fixed-seed 1 \
  2>&1 | tee "${TB_ROOT}/dvsim.log"
rc=${PIPESTATUS[0]}
set -e

if [[ "${rc}" -eq 0 ]]; then
  finish_test "PASS" 0
fi

finish_test "FAIL" "${rc}"
