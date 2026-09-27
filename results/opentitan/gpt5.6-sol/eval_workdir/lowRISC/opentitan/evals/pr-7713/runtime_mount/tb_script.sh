#!/bin/bash
cd /home/opentitan || exit 1
set +e

cat > hw/ip/aes/dv/env/seq_lib/aes_shadow_field_update_vseq.sv <<'SV'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class aes_shadow_field_update_vseq extends aes_base_vseq;
  `uvm_object_utils(aes_shadow_field_update_vseq)
  `uvm_object_new

  virtual task pre_start();
    super.pre_start();
    cfg.en_scb = 0;
  endtask

  virtual task body();
    bit [TL_DW-1:0] first_ctrl;
    bit [TL_DW-1:0] second_ctrl;
    bit [TL_DW-1:0] read_ctrl;
    bit             alert_triggered;
    string          alert_name;

    alert_name = ral.ctrl_shadowed.get_update_err_alert_name();
    first_ctrl = '0;
    second_ctrl = '0;
    alert_triggered = 0;

    csr_spinwait(.ptr(ral.status.idle), .exp_data(1'b1));

    // Keep all fields identical across the two writes except manual_operation.
    // On the fixed design, operation still commits while manual_operation is blocked.
    first_ctrl[0] = 1'b1;
    first_ctrl[6:1] = aes_pkg::AES_ECB;
    first_ctrl[9:7] = aes_pkg::AES_128;
    first_ctrl[10] = 1'b1;

    second_ctrl = first_ctrl;
    second_ctrl[10] = 1'b0;

    csr_wr(.ptr(ral.ctrl_shadowed), .value(first_ctrl), .en_shadow_wr(0), .blocking(1),
           .predict(0));
    shadow_reg_wr(ral.ctrl_shadowed, second_ctrl, alert_triggered);

    `DV_SPINWAIT(if (!alert_triggered) begin
                   while (!cfg.m_alert_agent_cfg[alert_name].vif.get_alert()) begin
                     cfg.clk_rst_vif.wait_clks(1);
                   end
                 end,
                 $sformatf("%0s update_err alert not detected", alert_name))
    `DV_SPINWAIT(cfg.m_alert_agent_cfg[alert_name].vif.wait_ack_complete();,
                 $sformatf("timeout for alert:%0s", alert_name))

    csr_rd(.ptr(ral.ctrl_shadowed), .value(read_ctrl), .blocking(1));

    `DV_CHECK_EQ(get_field_val(ral.ctrl_shadowed.operation, read_ctrl), 1'b1)
    `DV_CHECK_EQ(get_field_val(ral.ctrl_shadowed.manual_operation, read_ctrl), 1'b0)
    `DV_CHECK_EQ(get_field_val(ral.ctrl_shadowed.mode, read_ctrl), aes_pkg::AES_ECB)
    `DV_CHECK_EQ(get_field_val(ral.ctrl_shadowed.key_len, read_ctrl), aes_pkg::AES_128)
  endtask

endclass
SV

python - <<'PY'
from pathlib import Path

updates = [
    (
        Path("hw/ip/aes/dv/env/seq_lib/aes_vseq_list.sv"),
        '`include "aes_alert_reset_vseq.sv"\n',
        '`include "aes_alert_reset_vseq.sv"\n`include "aes_shadow_field_update_vseq.sv"\n',
    ),
    (
        Path("hw/ip/aes/dv/env/aes_env.core"),
        '      - seq_lib/aes_alert_reset_vseq.sv: {is_include_file: true}\n',
        '      - seq_lib/aes_alert_reset_vseq.sv: {is_include_file: true}\n'
        '      - seq_lib/aes_shadow_field_update_vseq.sv: {is_include_file: true}\n',
    ),
    (
        Path("hw/ip/aes/dv/aes_sim_cfg.hjson"),
        '    {\n'
        '      name: aes_alert_reset\n'
        '      uvm_test: aes_alert_reset_test\n'
        '      uvm_test_seq: aes_alert_reset_vseq\n'
        '    }\n',
        '    {\n'
        '      name: aes_alert_reset\n'
        '      uvm_test: aes_alert_reset_test\n'
        '      uvm_test_seq: aes_alert_reset_vseq\n'
        '    }\n'
        '    {\n'
        '      name: aes_shadow_field_update\n'
        '      uvm_test: aes_base_test\n'
        '      uvm_test_seq: aes_shadow_field_update_vseq\n'
        '      reseed: 1\n'
        '    }\n',
    ),
]

for path, needle, replacement in updates:
    text = path.read_text(encoding="utf-8")
    if replacement.strip() in text:
        continue
    if needle not in text:
        raise SystemExit(f"Failed to patch {path}: anchor not found")
    path.write_text(text.replace(needle, replacement), encoding="utf-8")
PY

python util/dvsim/dvsim.py \
  hw/ip/aes/dv/aes_sim_cfg.hjson \
  -i aes_shadow_field_update \
  -t vcs \
  --local \
  --max-parallel 1 \
  --scratch-root /home/opentitan/.tb_aes_shadow_field \
  --branch tbgen-7713 \
  --purge \
  --fixed-seed 1 \
  --no-rerun
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: aes_shadow_field_update ... PASS"
else
  echo "TEST: aes_shadow_field_update ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
