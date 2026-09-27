#!/bin/bash
set -uo pipefail

cd /home/opentitan

TEST_NAME="keymgr_cmd_onehot_fault"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SEQ_FILE="hw/ip/keymgr/dv/env/seq_lib/${TEST_NAME}_vseq.sv"
VSEQ_LIST="hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv"
ENV_CORE="hw/ip/keymgr/dv/env/keymgr_env.core"
SIM_CFG="hw/ip/keymgr/dv/keymgr_sim_cfg.hjson"

mkdir -p "${TB_ROOT}"
mkdir -p "${TB_ROOT}/pyhack"
rm -rf "${TB_ROOT}/scratch"

cat > "${TB_ROOT}/pyhack/sitecustomize.py" <<'EOF'
from premailer import premailer as _premailer

_orig_init = _premailer.Premailer.__init__


def _patched_init(self, *args, **kwargs):
    kwargs.setdefault("allow_loading_external_files", True)
    return _orig_init(self, *args, **kwargs)


_premailer.Premailer.__init__ = _patched_init
EOF

export PYTHONPATH="${TB_ROOT}/pyhack${PYTHONPATH:+:${PYTHONPATH}}"

cat > "${SEQ_FILE}" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class keymgr_cmd_onehot_fault_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_cmd_onehot_fault_vseq)
  `uvm_object_new

  localparam int AlertTimeoutClks = 200;
  localparam int StateTimeoutClks = 200;

  virtual task body();
    bit alert_seen;
    bit disabled_seen;
    bit [TL_DW-1:0] reg_val;
    uvm_hdl_data_t force_val = 1;

    // Reach StInit first so the next advance launches a KMAC-backed operation.
    keymgr_advance(.wait_done(1));

    cfg.en_scb = 0;
    $assertoff(0, "tb.keymgr_kmac_intf");
    $assertoff(0, "tb.dut.tlul_assert_device.gen_device.dDataKnown_A");
    cfg.keymgr_vif.force_cmds = 3'b111;
    cfg.keymgr_vif.is_cmd_err = 1'b1;

    // Start an advance operation without waiting so we can inject a transient multi-hot command.
    keymgr_advance(.wait_done(0));

    repeat (AlertTimeoutClks) begin
      csr_rd(.ptr(ral.op_status), .value(reg_val));
      if (reg_val == keymgr_pkg::OpWip) break;
      cfg.clk_rst_vif.wait_clks(1);
    end
    if (reg_val != keymgr_pkg::OpWip) begin
      `uvm_fatal(`gfn, "Timed out waiting for keymgr advance operation to enter OpWip")
    end

    if (!uvm_hdl_force("tb.dut.u_ctrl.adv_en_o", force_val)) begin
      `uvm_fatal(`gfn, "Failed to force tb.dut.u_ctrl.adv_en_o")
    end
    if (!uvm_hdl_force("tb.dut.u_ctrl.id_en_o", force_val)) begin
      `uvm_fatal(`gfn, "Failed to force tb.dut.u_ctrl.id_en_o")
    end
    if (!uvm_hdl_force("tb.dut.u_ctrl.gen_en_o", force_val)) begin
      `uvm_fatal(`gfn, "Failed to force tb.dut.u_ctrl.gen_en_o")
    end
    cfg.clk_rst_vif.wait_clks(1);
    void'(uvm_hdl_release("tb.dut.u_ctrl.adv_en_o"));
    void'(uvm_hdl_release("tb.dut.u_ctrl.id_en_o"));
    void'(uvm_hdl_release("tb.dut.u_ctrl.gen_en_o"));

    repeat (AlertTimeoutClks) begin
      if (cfg.m_alert_agent_cfg["fatal_fault_err"].vif.alert_tx_final.alert_p) begin
        alert_seen = 1'b1;
        break;
      end
      cfg.clk_rst_vif.wait_clks(1);
    end
    if (!alert_seen) begin
      `uvm_fatal(`gfn, "Timed out waiting for fatal_fault_err after multi-hot command fault")
    end
    check_fatal_alert_nonblocking("fatal_fault_err");

    repeat (StateTimeoutClks) begin
      csr_rd(.ptr(ral.working_state), .value(reg_val));
      if (reg_val == keymgr_pkg::StDisabled) begin
        disabled_seen = 1'b1;
        break;
      end
      cfg.clk_rst_vif.wait_clks(1);
    end
    if (!disabled_seen) begin
      `uvm_fatal(`gfn, "Timed out waiting for keymgr to enter StDisabled")
    end
  endtask : body

  task post_start();
    do_reset_at_end_of_seq = 1'b1;
    super.post_start();
    cfg.en_scb = 1'b1;
    $asserton(0, "tb.keymgr_kmac_intf");
    $asserton(0, "tb.dut.tlul_assert_device.gen_device.dDataKnown_A");
  endtask
endclass : keymgr_cmd_onehot_fault_vseq
EOF

python - <<'PY'
from pathlib import Path

def insert_after(path_str: str, anchor: str, block: str) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if block.strip() in text:
        return
    if anchor not in text:
        raise SystemExit(f"Anchor not found in {path}")
    text = text.replace(anchor, anchor + block, 1)
    path.write_text(text, encoding="utf-8")

insert_after(
    "/home/opentitan/hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv",
    '`include "keymgr_cmd_invalid_vseq.sv"\n',
    '`include "keymgr_cmd_onehot_fault_vseq.sv"\n',
)

insert_after(
    "/home/opentitan/hw/ip/keymgr/dv/env/keymgr_env.core",
    "      - seq_lib/keymgr_cmd_invalid_vseq.sv: {is_include_file: true}\n",
    "      - seq_lib/keymgr_cmd_onehot_fault_vseq.sv: {is_include_file: true}\n",
)

insert_after(
    "/home/opentitan/hw/ip/keymgr/dv/keymgr_sim_cfg.hjson",
    "    {\n      name: keymgr_cmd_invalid\n      uvm_test_seq: keymgr_cmd_invalid_vseq\n    }\n",
    "\n    {\n      name: keymgr_cmd_onehot_fault\n      uvm_test_seq: keymgr_cmd_onehot_fault_vseq\n    }\n",
)
PY

set +e
./util/dvsim/dvsim.py hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --no-rerun \
  --max-parallel 1 \
  --scratch-root "${TB_ROOT}/scratch" \
  --branch "${TEST_NAME}"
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
