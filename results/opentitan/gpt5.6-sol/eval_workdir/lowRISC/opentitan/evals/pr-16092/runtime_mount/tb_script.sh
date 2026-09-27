#!/bin/bash
cd /home/opentitan || exit 1
set +e

export PATH="/tools/riscv/bin:/tools/verible/bin:$PATH"

TB_NAME="keymgr_sideload_sparse_sec_cm"
TB_ROOT="/home/opentitan/.tb_${TB_NAME}"
export SCRATCH_ROOT="${TB_ROOT}/scratch"

mkdir -p "${TB_ROOT}"

python - <<'PY'
from pathlib import Path

root = Path("/home/opentitan")

vseq = root / "hw/ip/keymgr/dv/env/seq_lib/keymgr_sideload_sparse_sec_cm_vseq.sv"
vseq.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class keymgr_sideload_sparse_sec_cm_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_sideload_sparse_sec_cm_vseq)
  `uvm_object_new

  localparam string SideloadCtrlPath = "tb.dut.u_sideload_ctrl.u_state_regs";

  virtual task body();
    sec_cm_base_if_proxy if_proxy;
    bit [TL_DW-1:0] exp;

    cfg.en_scb = 0;
    cfg.keymgr_vif.en_chk = 0;
    ral.default_map.set_auto_predict(1);
    expect_fatal_alerts = 1;

    ral.intr_enable.op_done.set(1'b1);
    csr_update(.csr(ral.intr_enable));

    keymgr_advance();

    foreach (sec_cm_pkg::sec_cm_if_proxy_q[i]) begin
      `uvm_info(`gfn,
                $sformatf("sec_cm_proxy[%0d]=%s", i, sec_cm_pkg::sec_cm_if_proxy_q[i].path),
                UVM_LOW)
    end

    if_proxy = sec_cm_pkg::find_sec_cm_if_proxy(SideloadCtrlPath);
    sec_cm_fi_ctrl_svas(if_proxy, .enable(0));
    if_proxy.inject_fault();

    cfg.clk_rst_vif.wait_clks(3);
    wait_and_check_fatal_alert();

    exp[keymgr_pkg::FaultSideFsm] = 1'b1;
    csr_rd_check(.ptr(ral.fault_status), .compare_value(exp));
    check_after_fi();

    sec_cm_fi_ctrl_svas(if_proxy, .enable(1));
  endtask : body

  virtual function void sec_cm_fi_ctrl_svas(sec_cm_base_if_proxy if_proxy, bit enable);
    if (enable) begin
      $asserton(0, "tb.dut.u_ctrl.LoadKey_A");
      $asserton(0, "tb.dut.u_sideload_ctrl.KmacKeySource_a");
      $asserton(0, "tb.dut.u_ctrl.DataEn_A");
      $asserton(0, "tb.dut.u_ctrl.DataEnDis_A");
    end else begin
      $assertoff(0, "tb.dut.u_ctrl.LoadKey_A");
      $assertoff(0, "tb.dut.u_sideload_ctrl.KmacKeySource_a");
      $assertoff(0, "tb.dut.u_ctrl.DataEn_A");
      $assertoff(0, "tb.dut.u_ctrl.DataEnDis_A");
    end
  endfunction : sec_cm_fi_ctrl_svas
endclass : keymgr_sideload_sparse_sec_cm_vseq
""",
    encoding="utf-8",
)

vseq_list = root / "hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv"
text = vseq_list.read_text(encoding="utf-8")
line = '`include "keymgr_sideload_sparse_sec_cm_vseq.sv"\n'
if line not in text:
    vseq_list.write_text(text.rstrip() + "\n" + line, encoding="utf-8")

core = root / "hw/ip/keymgr/dv/env/keymgr_env.core"
text = core.read_text(encoding="utf-8")
line = "      - seq_lib/keymgr_sideload_sparse_sec_cm_vseq.sv: {is_include_file: true}\n"
anchor = "      - seq_lib/keymgr_stress_all_vseq.sv: {is_include_file: true}\n"
if line not in text:
    core.write_text(text.replace(anchor, anchor + line), encoding="utf-8")

sim_cfg = root / "hw/ip/keymgr/dv/keymgr_sim_cfg.hjson"
text = sim_cfg.read_text(encoding="utf-8")
block = """

    {
      name: keymgr_sideload_sparse_sec_cm
      uvm_test_seq: keymgr_sideload_sparse_sec_cm_vseq
      reseed: 1
      run_opts: ["+en_scb=0"]
    }"""
anchor = """
    {
      name: keymgr_stress_all
      uvm_test_seq: keymgr_stress_all_vseq
    }"""
if "name: keymgr_sideload_sparse_sec_cm" not in text:
    sim_cfg.write_text(text.replace(anchor, block + anchor), encoding="utf-8")
PY

rm -rf "${SCRATCH_ROOT}"
mkdir -p "${SCRATCH_ROOT}"

/usr/bin/timeout 1800 ./util/dvsim/dvsim.py hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i "${TB_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --max-parallel 1
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TB_NAME} ... PASS"
else
  echo "TEST: ${TB_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
