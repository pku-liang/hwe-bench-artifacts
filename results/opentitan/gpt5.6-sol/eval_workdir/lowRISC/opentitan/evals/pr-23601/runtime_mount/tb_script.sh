#!/bin/bash
set -uo pipefail

cd /home/opentitan || exit 1

TEST_NAME="csrng_ack_error_fifo_flush"
WORKDIR="/home/opentitan/.tb_${TEST_NAME}"
LOG="$WORKDIR/dvsim.log"

mkdir -p "$WORKDIR"

patch_dv_files() {
python - <<'PY'
from pathlib import Path


def replace_once(text: str, old: str, new: str) -> str:
    if old not in text:
        raise SystemExit(f"missing pattern: {old[:80]!r}")
    return text.replace(old, new, 1)


root = Path("/home/opentitan")

vseq = """// Copyright lowRISC contributors (OpenTitan project).
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class csrng_ack_error_fifo_flush_vseq extends csrng_base_vseq;
  `uvm_object_utils(csrng_ack_error_fifo_flush_vseq)
  `uvm_object_new

  localparam uint App = HW_APP0;

  csrng_item cs_item;
  bit        extra_ack_seen;

  task body();
    super.body();

    for (int i = 0; i < NUM_HW_APPS; i++) begin
      m_edn_push_seq[i] = push_pull_host_seq#(csrng_pkg::CSRNG_CMD_WIDTH)::type_id::create(
          $sformatf("m_edn_push_seq[%0d]", i));
    end

    cfg.m_edn_agent_cfg[App].cmd_zero_delays = 1'b1;
    cfg.m_edn_agent_cfg[App].m_cmd_push_agent_cfg.zero_delays = 1'b1;

    // Send an invalid header with one extra data word. On the buggy RTL, that leftover word is
    // interpreted as a second command header and triggers an unexpected extra ACK.
    cs_item = csrng_item::type_id::create("invalid_cmd_item");
    cs_item.acmd  = csrng_pkg::INV;
    cs_item.clen  = 4'h1;
    cs_item.flags = MuBi4True;
    cs_item.glen  = 12'h0;
    cs_item.cmd_data_q.delete();
    cs_item.cmd_data_q.push_back(32'h0000_0000);
    send_cmd_req(App, cs_item, .exp_sts(CMD_STS_INVALID_ACMD));

    extra_ack_seen = 1'b0;
    repeat (20) begin
      @(cfg.m_edn_agent_cfg[App].vif.mon_cb);
      if (cfg.m_edn_agent_cfg[App].vif.mon_cb.cmd_rsp.csrng_rsp_ack) begin
        extra_ack_seen = 1'b1;
        break;
      end
    end
    `DV_CHECK_EQ_FATAL(extra_ack_seen, 1'b0)

    cs_item = csrng_item::type_id::create("valid_cmd_item");
    cs_item.acmd  = csrng_pkg::UNI;
    cs_item.clen  = 4'h0;
    cs_item.flags = MuBi4True;
    cs_item.glen  = 12'h0;
    cs_item.cmd_data_q.delete();
    send_cmd_req(App, cs_item);
  endtask
endclass
"""

test = """// Copyright lowRISC contributors (OpenTitan project).
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class csrng_ack_error_fifo_flush_test extends csrng_base_test;
  `uvm_component_utils(csrng_ack_error_fifo_flush_test)
  `uvm_component_new

  function void configure_env();
    super.configure_env();

    cfg.en_scb                          = 0;
    cfg.otp_en_cs_sw_app_read_pct       = 100;
    cfg.otp_en_cs_sw_app_read_inval_pct = 0;
    cfg.lc_hw_debug_en_pct              = 100;
    cfg.regwen_pct                      = 100;
    cfg.enable_pct                      = 100;
    cfg.sw_app_enable_pct               = 100;
    cfg.read_int_state_pct              = 100;
    cfg.fips_force_enable_pct           = 0;
    cfg.check_int_state_pct             = 0;
    cfg.use_invalid_mubi                = 0;

    `DV_CHECK_RANDOMIZE_FATAL(cfg)
  endfunction
endclass
"""

(root / "hw/ip/csrng/dv/env/seq_lib/csrng_ack_error_fifo_flush_vseq.sv").write_text(vseq)
(root / "hw/ip/csrng/dv/tests/csrng_ack_error_fifo_flush_test.sv").write_text(test)

vseq_list_path = root / "hw/ip/csrng/dv/env/seq_lib/csrng_vseq_list.sv"
text = vseq_list_path.read_text()
if 'csrng_ack_error_fifo_flush_vseq.sv' not in text:
    text = replace_once(
        text,
        '`include "csrng_regwen_vseq.sv"\n',
        '`include "csrng_ack_error_fifo_flush_vseq.sv"\n`include "csrng_regwen_vseq.sv"\n',
    )
    vseq_list_path.write_text(text)

env_core_path = root / "hw/ip/csrng/dv/env/csrng_env.core"
text = env_core_path.read_text()
if 'seq_lib/csrng_ack_error_fifo_flush_vseq.sv' not in text:
    text = replace_once(
        text,
        '      - seq_lib/csrng_regwen_vseq.sv: {is_include_file: true}\n',
        '      - seq_lib/csrng_ack_error_fifo_flush_vseq.sv: {is_include_file: true}\n'
        '      - seq_lib/csrng_regwen_vseq.sv: {is_include_file: true}\n',
    )
    env_core_path.write_text(text)

test_pkg_path = root / "hw/ip/csrng/dv/tests/csrng_test_pkg.sv"
text = test_pkg_path.read_text()
if 'csrng_ack_error_fifo_flush_test.sv' not in text:
    text = replace_once(
        text,
        '`include "csrng_regwen_test.sv"\n',
        '`include "csrng_ack_error_fifo_flush_test.sv"\n`include "csrng_regwen_test.sv"\n',
    )
    test_pkg_path.write_text(text)

test_core_path = root / "hw/ip/csrng/dv/tests/csrng_test.core"
text = test_core_path.read_text()
if 'csrng_ack_error_fifo_flush_test.sv' not in text:
    text = replace_once(
        text,
        '      - csrng_regwen_test.sv: {is_include_file: true}\n',
        '      - csrng_ack_error_fifo_flush_test.sv: {is_include_file: true}\n'
        '      - csrng_regwen_test.sv: {is_include_file: true}\n',
    )
    test_core_path.write_text(text)

sim_cfg_path = root / "hw/ip/csrng/dv/csrng_sim_cfg.hjson"
text = sim_cfg_path.read_text()
if 'name: csrng_ack_error_fifo_flush' not in text:
    text = replace_once(
        text,
        "    {\n      name: csrng_regwen\n      uvm_test: csrng_regwen_test\n      uvm_test_seq: csrng_regwen_vseq\n    }\n",
        "    {\n      name: csrng_regwen\n      uvm_test: csrng_regwen_test\n      uvm_test_seq: csrng_regwen_vseq\n    }\n\n"
        "    {\n      name: csrng_ack_error_fifo_flush\n      uvm_test: csrng_ack_error_fifo_flush_test\n      uvm_test_seq: csrng_ack_error_fifo_flush_vseq\n      reseed: 1\n    }\n",
    )
    sim_cfg_path.write_text(text)

scoreboard_path = root / "hw/ip/csrng/dv/env/csrng_scoreboard.sv"
text = scoreboard_path.read_text()
if "`gmv(ral.fips_force)[app]" in text:
    text = replace_once(
        text,
        "    bit [CSRNG_BUS_WIDTH-1:0] seed_material;\n    bit compliance_previous = cfg.compliance[app];\n",
        "    bit [CSRNG_BUS_WIDTH-1:0] seed_material;\n"
        "    bit [3:0]                 fips_force_val = `gmv(ral.fips_force);\n"
        "    bit compliance_previous = cfg.compliance[app];\n",
    )
    text = replace_once(
        text,
        "    cfg.compliance[app]     = fips || ((`gmv(ral.ctrl.fips_force_enable) == MuBi4True) &&\n"
        "                                        `gmv(ral.fips_force)[app]);\n",
        "    cfg.compliance[app]     = fips || ((`gmv(ral.ctrl.fips_force_enable) == MuBi4True) &&\n"
        "                                        fips_force_val[app]);\n",
    )
    text = replace_once(
        text,
        "    bit [CSRNG_BUS_WIDTH-1:0]   seed_material;\n    bit compliance_previous = cfg.compliance[app];\n",
        "    bit [CSRNG_BUS_WIDTH-1:0]   seed_material;\n"
        "    bit [3:0]                   fips_force_val = `gmv(ral.fips_force);\n"
        "    bit compliance_previous = cfg.compliance[app];\n",
    )
    text = replace_once(
        text,
        "  function void ctr_drbg_uninstantiate(uint app);\n    `uvm_info(`gfn, $sformatf(\"Uninstantiate of app %0d\", app), UVM_MEDIUM)\n",
        "  function void ctr_drbg_uninstantiate(uint app);\n"
        "    bit [3:0] fips_force_val = `gmv(ral.fips_force);\n"
        "    `uvm_info(`gfn, $sformatf(\"Uninstantiate of app %0d\", app), UVM_MEDIUM)\n",
    )
    text = text.replace("`gmv(ral.fips_force)[app]", "fips_force_val[app]")
    scoreboard_path.write_text(text)
PY
}

run_test() {
  patch_dv_files || return $?
  timeout 1800s ./util/dvsim/dvsim.py \
    hw/ip/csrng/dv/csrng_sim_cfg.hjson \
    -i "$TEST_NAME" \
    -t vcs \
    --fixed-seed 1 \
    --build-seed 1 \
    2>&1 | tee "$LOG"
  return ${PIPESTATUS[0]}
}

run_test
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  if [[ $rc -eq 124 ]]; then
    echo "[ERROR] ${TEST_NAME} timed out after 1800 seconds" >&2
  fi
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit $rc
