#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="edn_boot_to_sw"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SCRATCH_ROOT="${TB_ROOT}/scratch"
LOG="${TB_ROOT}/dvsim.log"

mkdir -p "${TB_ROOT}"
rm -rf "${SCRATCH_ROOT}"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

python - <<'PY'
from pathlib import Path

seq_path = Path("hw/ip/edn/dv/env/seq_lib/edn_boot_to_sw_vseq.sv")
test_path = Path("hw/ip/edn/dv/tests/edn_boot_to_sw_test.sv")
vseq_list_path = Path("hw/ip/edn/dv/env/seq_lib/edn_vseq_list.sv")
test_pkg_path = Path("hw/ip/edn/dv/tests/edn_test_pkg.sv")
sim_cfg_path = Path("hw/ip/edn/dv/edn_sim_cfg.hjson")
env_core_path = Path("hw/ip/edn/dv/env/edn_env.core")
test_core_path = Path("hw/ip/edn/dv/tests/edn_test.core")

seq_path.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class edn_boot_to_sw_vseq extends edn_base_vseq;
  `uvm_object_utils(edn_boot_to_sw_vseq)
  `uvm_object_new

  localparam int BootDoneTimeoutClks = 200;
  localparam int SwModeTimeoutClks = 200;
  localparam int CmdReadyTimeoutClks = 50;

  task automatic wait_for_main_sm_state(state_e exp_state, int timeout_clks, string state_name);
    string state_path;
    uvm_hdl_data_t val;
    bit reached;

    state_path = cfg.edn_vif.sm_err_path("edn_main_sm");
    reached = 1'b0;

    repeat (timeout_clks) begin
      `DV_CHECK(uvm_hdl_read(state_path, val))
      if (state_e'(val) == exp_state) begin
        reached = 1'b1;
        break;
      end
      cfg.clk_rst_vif.wait_clks(1);
    end

    `DV_CHECK_FATAL(reached,
                    $sformatf("Timed out waiting for %s, last main_sm_state=0x%0h",
                              state_name, val))
  endtask

  task automatic wait_for_cmd_ready();
    bit [TL_DW-1:0] sw_cmd_sts;
    bit reached;

    reached = 1'b0;
    repeat (CmdReadyTimeoutClks) begin
      csr_rd(.ptr(ral.sw_cmd_sts), .value(sw_cmd_sts), .backdoor(1'b1));
      if (sw_cmd_sts[0]) begin
        reached = 1'b1;
        break;
      end
      cfg.clk_rst_vif.wait_clks(1);
    end

    `DV_CHECK_FATAL(reached, "Timed out waiting for SW_CMD_STS.CMD_RDY after boot exit")
  endtask

  task body();
    super.body();

    wait_for_main_sm_state(BootDone, BootDoneTimeoutClks, "BootDone");

    ral.ctrl.boot_req_mode.set(MuBi4False);
    csr_update(.csr(ral.ctrl));

    wait_for_main_sm_state(SWPortMode, SwModeTimeoutClks, "SWPortMode");
    wait_for_cmd_ready();

    wr_cmd(.cmd_type(edn_env_pkg::Sw),
           .acmd(csrng_pkg::INS),
           .clen(0),
           .flags(MuBi4False),
           .glen(1),
           .mode(edn_env_pkg::SwMode));

    wr_cmd(.cmd_type(edn_env_pkg::Sw),
           .acmd(csrng_pkg::UNI),
           .clen(0),
           .flags(MuBi4False),
           .glen(0),
           .mode(edn_env_pkg::SwMode));
  endtask

endclass
""",
    encoding="utf-8",
)

test_path.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class edn_boot_to_sw_test extends edn_base_test;
  `uvm_component_utils(edn_boot_to_sw_test)
  `uvm_component_new

  function void configure_env();
    super.configure_env();

    cfg.m_csrng_agent_cfg.cmd_zero_delays = 1;
    cfg.m_csrng_agent_cfg.min_cmd_ack_dly = 0;
    cfg.m_csrng_agent_cfg.max_cmd_ack_dly = 0;
    cfg.m_csrng_agent_cfg.min_genbits_dly = 0;
    cfg.m_csrng_agent_cfg.max_genbits_dly = 0;
    cfg.m_csrng_agent_cfg.min_cmd_rdy_dly = 0;
    cfg.m_csrng_agent_cfg.max_cmd_rdy_dly = 0;

    cfg.boot_req_mode_pct = 100;
    cfg.auto_req_mode_pct = 0;
    cfg.min_num_boot_reqs = 1;
    cfg.max_num_boot_reqs = 1;

    `DV_CHECK_RANDOMIZE_FATAL(cfg)

    cfg.enable = prim_mubi_pkg::MuBi4True;
    cfg.boot_req_mode = prim_mubi_pkg::MuBi4True;
    cfg.auto_req_mode = prim_mubi_pkg::MuBi4False;
    cfg.num_boot_reqs = 1;
    cfg.num_endpoints = MIN_NUM_ENDPOINTS;
    cfg.force_disable = 0;
    cfg.use_invalid_mubi = 0;

    `uvm_info(`gfn, $sformatf("%s", cfg.convert2string()), UVM_HIGH)
  endfunction
endclass
""",
    encoding="utf-8",
)

vseq_include = '`include "edn_boot_to_sw_vseq.sv"\n'
vseq_text = vseq_list_path.read_text(encoding="utf-8")
if vseq_include not in vseq_text:
    vseq_list_path.write_text(vseq_text + vseq_include, encoding="utf-8")

test_include = '  `include "edn_boot_to_sw_test.sv"\n'
test_pkg_text = test_pkg_path.read_text(encoding="utf-8")
if test_include not in test_pkg_text:
    test_pkg_text = test_pkg_text.replace("endpackage\n", test_include + "\nendpackage\n")
    test_pkg_path.write_text(test_pkg_text, encoding="utf-8")

env_core_entry = '      - seq_lib/edn_boot_to_sw_vseq.sv: {is_include_file: true}\n'
env_core_text = env_core_path.read_text(encoding="utf-8")
if env_core_entry not in env_core_text:
    marker = '      - seq_lib/edn_disable_auto_req_mode_vseq.sv: {is_include_file: true}\n'
    env_core_text = env_core_text.replace(marker, marker + env_core_entry)
    env_core_path.write_text(env_core_text, encoding="utf-8")

test_core_entry = '      - edn_boot_to_sw_test.sv: {is_include_file: true}\n'
test_core_text = test_core_path.read_text(encoding="utf-8")
if test_core_entry not in test_core_text:
    marker = '      - edn_disable_auto_req_mode_test.sv: {is_include_file: true}\n'
    test_core_text = test_core_text.replace(marker, marker + test_core_entry)
    test_core_path.write_text(test_core_text, encoding="utf-8")

test_entry = """
    {
      name: edn_boot_to_sw
      uvm_test: edn_boot_to_sw_test
      uvm_test_seq: edn_boot_to_sw_vseq
      reseed: 1
    }
"""
sim_cfg_text = sim_cfg_path.read_text(encoding="utf-8")
if "name: edn_boot_to_sw" not in sim_cfg_text:
    marker = "  ]\n\n  // List of regressions.\n"
    sim_cfg_text = sim_cfg_text.replace(marker, test_entry + "\n" + marker)
    sim_cfg_path.write_text(sim_cfg_text, encoding="utf-8")
PY

set +e
timeout 1800 python util/dvsim/dvsim.py \
    hw/ip/edn/dv/edn_sim_cfg.hjson \
    -i "${TEST_NAME}" \
    -t vcs \
    --local \
    --branch tbgen \
    --scratch-root "${SCRATCH_ROOT}" \
    --max-parallel 1 \
    --build-seed 1 \
    --fixed-seed 1 \
    --build-timeout-mins 25 \
    --run-timeout-mins 5 \
    --no-rerun \
    --purge \
    -v m >"${LOG}" 2>&1
run_rc=$?
set -e

if [[ ${run_rc} -eq 0 ]]; then
  emit_result "PASS"
  exit 0
fi

echo "[INFO] Full DV log: ${LOG}"
tail -n 200 "${LOG}" || true
emit_result "FAIL"
exit "${run_rc}"
