#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="rom_ctrl_kmac_valid_hold_chk"
SCRATCH_ROOT="/home/opentitan/.tb_${TEST_NAME}"

python - <<'PY'
from pathlib import Path

vseq = """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class rom_ctrl_kmac_valid_hold_chk_vseq extends rom_ctrl_base_vseq;
  `uvm_object_utils(rom_ctrl_kmac_valid_hold_chk_vseq)

  `uvm_object_new

  localparam string KmacReadyPath = "tb.kmac_app_if.req_data_if.ready_int";
  localparam string KmacValidPath = "tb.kmac_data_out.valid";
  localparam string FsmStatePath =
      "tb.dut.gen_fsm_scramble_enabled.u_checker_fsm.state_q";

  task body();
    bit valid;
    bit saw_valid;

    $assertoff(0, "tb.dut.KeymgrValidChk_A");
    $assertoff(0, "tb.kmac_app_if.req_data_if.H_DataStableWhenValidAndNotReady_A");

    if (!uvm_hdl_force(KmacReadyPath, 1'b0)) begin
      `uvm_fatal(`gfn, $sformatf("Failed to force %s", KmacReadyPath))
    end

    repeat (100) begin
      @(posedge cfg.clk_rst_vif.clk);
      if (!uvm_hdl_read(KmacValidPath, valid)) begin
        `uvm_fatal(`gfn, $sformatf("Failed to read %s", KmacValidPath))
      end
      if (valid) begin
        saw_valid = 1'b1;
        break;
      end
    end
    if (!saw_valid) begin
      `uvm_fatal(`gfn, "Timed out waiting for a pending KMAC beat")
    end

    @(negedge cfg.clk_rst_vif.clk);
    if (!uvm_hdl_force(FsmStatePath, rom_ctrl_pkg::Invalid)) begin
      `uvm_fatal(`gfn, $sformatf("Failed to force %s", FsmStatePath))
    end
    @(posedge cfg.clk_rst_vif.clk);
    if (!uvm_hdl_release(FsmStatePath)) begin
      `uvm_fatal(`gfn, $sformatf("Failed to release %s", FsmStatePath))
    end

    repeat (3) begin
      @(posedge cfg.clk_rst_vif.clk);
      if (!uvm_hdl_read(KmacValidPath, valid)) begin
        `uvm_fatal(`gfn, $sformatf("Failed to read %s", KmacValidPath))
      end
      if (!valid) begin
        `uvm_fatal(`gfn, "KMAC valid dropped before ready after injected fault")
      end
    end

    if (!uvm_hdl_release(KmacReadyPath)) begin
      `uvm_fatal(`gfn, $sformatf("Failed to release %s", KmacReadyPath))
    end

    repeat (10) @(posedge cfg.clk_rst_vif.clk);
    dut_init();

    $asserton(0, "tb.kmac_app_if.req_data_if.H_DataStableWhenValidAndNotReady_A");
    $asserton(0, "tb.dut.KeymgrValidChk_A");
  endtask : body

endclass : rom_ctrl_kmac_valid_hold_chk_vseq
"""

vseq_path = Path("hw/ip/rom_ctrl/dv/env/seq_lib/rom_ctrl_kmac_valid_hold_chk_vseq.sv")
vseq_path.write_text(vseq, encoding="utf-8")

core_path = Path("hw/ip/rom_ctrl/dv/env/rom_ctrl_env.core")
core_text = core_path.read_text(encoding="utf-8")
core_entry = "      - seq_lib/rom_ctrl_kmac_valid_hold_chk_vseq.sv: {is_include_file: true}\n"
if core_entry not in core_text:
    anchor = "      - seq_lib/rom_ctrl_kmac_err_chk_vseq.sv: {is_include_file: true}\n"
    if anchor not in core_text:
        raise SystemExit("Missing rom_ctrl_env.core anchor for custom vseq")
    core_text = core_text.replace(anchor, anchor + core_entry)
    core_path.write_text(core_text, encoding="utf-8")

list_path = Path("hw/ip/rom_ctrl/dv/env/seq_lib/rom_ctrl_vseq_list.sv")
list_text = list_path.read_text(encoding="utf-8")
list_entry = '`include "rom_ctrl_kmac_valid_hold_chk_vseq.sv"\n'
if list_entry not in list_text:
    anchor = '`include "rom_ctrl_kmac_err_chk_vseq.sv"\n'
    if anchor not in list_text:
        raise SystemExit("Missing rom_ctrl_vseq_list.sv anchor for custom vseq")
    list_text = list_text.replace(anchor, anchor + list_entry)
    list_path.write_text(list_text, encoding="utf-8")
PY

mkdir -p "${SCRATCH_ROOT}"

set +e
./util/dvsim/dvsim.py hw/ip/rom_ctrl/dv/rom_ctrl_sim_cfg.hjson \
  -i rom_ctrl_smoke \
  -t vcs \
  --fixed-seed 1 \
  --reseed 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --run-opts "+UVM_TEST_SEQ=rom_ctrl_kmac_valid_hold_chk_vseq +en_scb=0"
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
