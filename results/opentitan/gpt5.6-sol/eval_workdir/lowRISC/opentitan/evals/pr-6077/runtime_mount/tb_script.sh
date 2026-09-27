#!/bin/bash
set -euo pipefail

cd /home/opentitan

python - <<'PY'
from pathlib import Path

root = Path("/home/opentitan")

utils_path = root / "util/dvsim/utils.py"
utils_text = utils_path.read_text()
old = """    html_text = transform(html_text,
                          external_styles=css_file,
                          cssutils_logging_level=log.ERROR)
"""
new = """    html_text = transform(html_text,
                          external_styles=css_file,
                          cssutils_logging_level=log.ERROR,
                          allow_loading_external_files=True)
"""
if old in utils_text and "allow_loading_external_files=True" not in utils_text:
    utils_path.write_text(utils_text.replace(old, new))

vseq_path = root / "hw/ip/otp_ctrl/dv/env/seq_lib/otp_ctrl_local_escalation_vseq.sv"
vseq_path.write_text("""// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Trigger a fatal background check timeout and verify that OTP invalidates
// all buffered outputs, not just the FSM that observed the fatal condition.
class otp_ctrl_local_escalation_vseq extends otp_ctrl_base_vseq;
  `uvm_object_utils(otp_ctrl_local_escalation_vseq)

  `uvm_object_new

  localparam uint CheckPeriod       = 1;
  localparam uint CheckWaitCycles   = ((CheckPeriod + 1) << 8) + 10;
  localparam uint EscalationTimeout = 50;

  task body();
    bit alert_seen;
    bit outputs_invalidated;

    cfg.en_scb = 0;

    `DV_CHECK_EQ(cfg.otp_ctrl_vif.otp_hw_cfg_o.valid, lc_ctrl_pkg::On)
    `DV_CHECK_EQ(cfg.otp_ctrl_vif.lc_data_o.valid, 1'b1)

    csr_wr(ral.integrity_check_period, CheckPeriod);

    csr_spinwait(.ptr(ral.status.check_pending),
                 .exp_data(1),
                 .timeout_ns(cfg.clk_rst_vif.clk_period_ps / 1000 * CheckWaitCycles));
    csr_spinwait(.ptr(ral.status.check_pending), .exp_data(0));

    csr_wr(ral.check_timeout, 1);

    repeat (CheckWaitCycles) begin
      if (cfg.m_alert_agent_cfg["fatal_check_error"].vif.get_alert()) begin
        alert_seen = 1'b1;
        break;
      end
      cfg.clk_rst_vif.wait_clks(1);
    end
    `DV_CHECK_FATAL(alert_seen, "Timeout waiting for fatal_check_error")
    check_fatal_alert_nonblocking("fatal_check_error");

    repeat (EscalationTimeout) begin
      if (cfg.otp_ctrl_vif.otp_hw_cfg_o.valid == lc_ctrl_pkg::Off &&
          cfg.otp_ctrl_vif.lc_data_o.valid == 1'b0) begin
        outputs_invalidated = 1'b1;
        break;
      end
      cfg.clk_rst_vif.wait_clks(1);
    end
    `DV_CHECK_FATAL(outputs_invalidated,
                    "Timed out waiting for OTP outputs to invalidate after a fatal alert")
  endtask

  virtual task post_start();
    if (do_apply_reset) begin
      dut_init();
    end else wait(0);

    #1ps;
    cfg.en_scb = 1;
    super.post_start();
  endtask
endclass
""")

core_path = root / "hw/ip/otp_ctrl/dv/env/otp_ctrl_env.core"
core_text = core_path.read_text()
core_entry = "      - seq_lib/otp_ctrl_local_escalation_vseq.sv: {is_include_file: true}\n"
if core_entry not in core_text:
    needle = "      - seq_lib/otp_ctrl_background_chks_vseq.sv: {is_include_file: true}\n"
    if needle not in core_text:
        raise SystemExit("Failed to patch otp_ctrl_env.core")
    core_path.write_text(core_text.replace(needle, needle + core_entry))

vseq_list_path = root / "hw/ip/otp_ctrl/dv/env/seq_lib/otp_ctrl_vseq_list.sv"
vseq_list_text = vseq_list_path.read_text()
include_line = '`include "otp_ctrl_local_escalation_vseq.sv"\n'
if include_line not in vseq_list_text:
    needle = '`include "otp_ctrl_background_chks_vseq.sv"\n'
    if needle not in vseq_list_text:
        raise SystemExit("Failed to patch otp_ctrl_vseq_list.sv")
    vseq_list_path.write_text(vseq_list_text.replace(needle, needle + include_line))

sim_cfg_path = root / "hw/ip/otp_ctrl/dv/otp_ctrl_sim_cfg.hjson"
sim_cfg_text = sim_cfg_path.read_text()
test_block = """
    {
      name: otp_ctrl_local_escalation
      uvm_test_seq: otp_ctrl_local_escalation_vseq
      reseed: 1
    }
"""
if "name: otp_ctrl_local_escalation" not in sim_cfg_text:
    needle = """    {
      name: otp_ctrl_background_chks
      uvm_test_seq: otp_ctrl_background_chks_vseq
      reseed: 10
    }
"""
    if needle not in sim_cfg_text:
        raise SystemExit("Failed to patch otp_ctrl_sim_cfg.hjson")
    sim_cfg_path.write_text(sim_cfg_text.replace(needle, needle + test_block))
PY

scratch_root=/home/opentitan/.tb_otp_local_escalation
run_log=/home/opentitan/.tb_otp_local_escalation.log
rm -rf "$scratch_root"
rm -f "$run_log"

set +e
timeout 1800 python util/dvsim/dvsim.py hw/ip/otp_ctrl/dv/otp_ctrl_sim_cfg.hjson \
  -i otp_ctrl_local_escalation \
  -t vcs \
  --local \
  -mp 1 \
  --fixed-seed 1 \
  --scratch-root "$scratch_root" \
  2>&1 | tee "$run_log"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: otp_ctrl_local_escalation ... PASS"
else
  echo "TEST: otp_ctrl_local_escalation ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
