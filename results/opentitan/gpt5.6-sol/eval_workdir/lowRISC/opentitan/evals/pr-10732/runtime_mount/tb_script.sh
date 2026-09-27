#!/bin/bash
cd /home/opentitan || exit 1
set -uo pipefail

TEST_NAME="rstmgr_non_aon_por"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SEQ_FILE="/home/opentitan/hw/ip/rstmgr/dv/env/seq_lib/${TEST_NAME}_vseq.sv"
VSEQ_LIST="/home/opentitan/hw/ip/rstmgr/dv/env/seq_lib/rstmgr_vseq_list.sv"
ENV_CORE="/home/opentitan/hw/ip/rstmgr/dv/env/rstmgr_env.core"
SIM_CFG="/home/opentitan/hw/ip/rstmgr/dv/rstmgr_sim_cfg.hjson"
LOG_FILE="${TB_ROOT}/dvsim.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_ROOT}"
mkdir -p "${TB_ROOT}"

cat > "${SEQ_FILE}" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class rstmgr_non_aon_por_vseq extends rstmgr_base_vseq;
  `uvm_object_utils(rstmgr_non_aon_por_vseq)

  `uvm_object_new

  localparam int NonAonDomain = rstmgr_pkg::Domain0Sel;
  localparam int AonSettleClks = 4;
  localparam int RestartTimeoutClks = 40;

  task stop_fast_clocks();
    cfg.clk_rst_vif.stop_clk();
    cfg.io_clk_rst_vif.stop_clk();
    cfg.io_div2_clk_rst_vif.stop_clk();
    cfg.io_div4_clk_rst_vif.stop_clk();
    cfg.main_clk_rst_vif.stop_clk();
    cfg.usb_clk_rst_vif.stop_clk();
  endtask

  task start_fast_clocks();
    fork
      cfg.clk_rst_vif.start_clk();
      cfg.io_clk_rst_vif.start_clk();
      cfg.io_div2_clk_rst_vif.start_clk();
      cfg.io_div4_clk_rst_vif.start_clk();
      cfg.main_clk_rst_vif.start_clk();
      cfg.usb_clk_rst_vif.start_clk();
    join
  endtask

  task body();
    cfg.pwrmgr_rstmgr_sva_vif.disable_sva = 1'b1;
    cfg.clk_rst_vif.wait_clks(5);
    cfg.aon_clk_rst_vif.wait_clks(2);

    `DV_CHECK_EQ(cfg.rstmgr_vif.por_n[NonAonDomain], 1'b1)
    `DV_CHECK_EQ(cfg.rstmgr_vif.resets_o.rst_por_aon_n[NonAonDomain], 1'b1)
    `DV_CHECK_EQ(cfg.rstmgr_vif.pwr_o.rst_lc_src_n[NonAonDomain], 1'b1)
    `DV_CHECK_EQ(cfg.rstmgr_vif.pwr_o.rst_sys_src_n[NonAonDomain], 1'b1)

    `uvm_info(`gfn, "Drive non-AON POR low while fast clocks are stopped.", UVM_MEDIUM)
    stop_fast_clocks();
    cfg.rstmgr_vif.por_n[NonAonDomain] = 1'b0;
    cfg.aon_clk_rst_vif.wait_clks(AonSettleClks);

    `DV_CHECK_EQ(cfg.rstmgr_vif.resets_o.rst_por_aon_n[NonAonDomain], 1'b0,
                 "Expected non-AON POR reset to assert")
    `DV_CHECK_EQ(cfg.rstmgr_vif.pwr_o.rst_lc_src_n[NonAonDomain], 1'b0,
                 "Expected lc source reset to assert without clk_i")
    `DV_CHECK_EQ(cfg.rstmgr_vif.pwr_o.rst_sys_src_n[NonAonDomain], 1'b0,
                 "Expected sys source reset to assert without clk_i")

    `uvm_info(`gfn, "Release non-AON POR and restart fast clocks.", UVM_MEDIUM)
    cfg.rstmgr_vif.por_n[NonAonDomain] = 1'b1;
    cfg.aon_clk_rst_vif.wait_clks(AonSettleClks);
    start_fast_clocks();
    `DV_SPINWAIT_EXIT(wait (cfg.rstmgr_vif.pwr_o.rst_lc_src_n[NonAonDomain] == 1'b1 &&
                            cfg.rstmgr_vif.pwr_o.rst_sys_src_n[NonAonDomain] == 1'b1);,
                      cfg.clk_rst_vif.wait_clks(RestartTimeoutClks);,
                      "timeout waiting for lc/sys reset release after POR recovery")

    `DV_CHECK_EQ(cfg.rstmgr_vif.resets_o.rst_por_aon_n[NonAonDomain], 1'b1)
    `DV_CHECK_EQ(cfg.rstmgr_vif.pwr_o.rst_lc_src_n[NonAonDomain], 1'b1)
    `DV_CHECK_EQ(cfg.rstmgr_vif.pwr_o.rst_sys_src_n[NonAonDomain], 1'b1)
    cfg.pwrmgr_rstmgr_sva_vif.disable_sva = 1'b0;
  endtask
endclass
EOF

if ! python - <<'PY'
from pathlib import Path

vseq_list = Path("/home/opentitan/hw/ip/rstmgr/dv/env/seq_lib/rstmgr_vseq_list.sv")
include_line = '`include "rstmgr_non_aon_por_vseq.sv"'
text = vseq_list.read_text(encoding="utf-8")
if include_line not in text:
    marker = '`include "rstmgr_common_vseq.sv"'
    if marker not in text:
        raise SystemExit(f"marker not found in {vseq_list}")
    text = text.replace(marker, include_line + "\n" + marker)
    vseq_list.write_text(text, encoding="utf-8")

env_core = Path("/home/opentitan/hw/ip/rstmgr/dv/env/rstmgr_env.core")
core_line = '      - seq_lib/rstmgr_non_aon_por_vseq.sv: {is_include_file: true}'
text = env_core.read_text(encoding="utf-8")
if "seq_lib/rstmgr_non_aon_por_vseq.sv" not in text:
    marker = '      - seq_lib/rstmgr_common_vseq.sv: {is_include_file: true}'
    if marker not in text:
        raise SystemExit(f"marker not found in {env_core}")
    text = text.replace(marker, core_line + "\n" + marker)
    env_core.write_text(text, encoding="utf-8")

sim_cfg = Path("/home/opentitan/hw/ip/rstmgr/dv/rstmgr_sim_cfg.hjson")
entry = """    {
      name: rstmgr_non_aon_por
      uvm_test_seq: rstmgr_non_aon_por_vseq
      reseed: 1
    }
"""
text = sim_cfg.read_text(encoding="utf-8")
if "name: rstmgr_non_aon_por" not in text:
    marker = "    // TODO: add more tests here\n"
    if marker not in text:
        raise SystemExit(f"marker not found in {sim_cfg}")
    text = text.replace(marker, entry + marker)
    sim_cfg.write_text(text, encoding="utf-8")

tb = Path("/home/opentitan/hw/ip/rstmgr/dv/tb.sv")
disable_block = """  initial begin
    dut.pwrmgr_rstmgr_sva_if.disable_sva = 1'b1;
  end

"""
text = tb.read_text(encoding="utf-8")
if "dut.pwrmgr_rstmgr_sva_if.disable_sva = 1'b1;" not in text:
    marker = "  initial begin\n    // drive clk and rst_n from clk_rst_if\n"
    if marker not in text:
        raise SystemExit(f"marker not found in {tb}")
    text = text.replace(marker, disable_block + marker)
    tb.write_text(text, encoding="utf-8")
PY
then
  emit_result FAIL
  exit 1
fi

if ! source /etc/opentitan_tools_path.sh; then
  emit_result FAIL
  exit 1
fi

timeout 1700s ./util/dvsim/dvsim.py hw/ip/rstmgr/dv/rstmgr_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --reseed 1 \
  --max-parallel 1 \
  --scratch-root "${TB_ROOT}" \
  2>&1 | tee "${LOG_FILE}"
rc=${PIPESTATUS[0]}

if [ "${rc}" -eq 0 ]; then
  emit_result PASS
else
  emit_result FAIL
fi
exit "${rc}"
