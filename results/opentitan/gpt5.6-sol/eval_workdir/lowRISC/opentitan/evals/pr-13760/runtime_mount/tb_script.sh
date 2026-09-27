#!/bin/bash
set -uo pipefail

TEST_NAME="entropy_src_recov_alert_pulse"
TB_ROOT="/home/opentitan/.tb_entropy_src_alert_scb"
LOG_FILE="${TB_ROOT}/dvsim.log"

emit_result() {
  local rc="$1"
  echo "HWE_BENCH_RESULTS_START"
  if [[ "$rc" -eq 0 ]]; then
    echo "TEST: ${TEST_NAME} ... PASS"
  else
    echo "TEST: ${TEST_NAME} ... FAIL"
  fi
  echo "HWE_BENCH_RESULTS_END"
}

main() {
  set -e
  cd /home/opentitan

  mkdir -p "${TB_ROOT}"

  python - <<'PY'
from pathlib import Path

test_file = Path("hw/ip/entropy_src/dv/tests/entropy_src_field_alert_pulse_test.sv")
test_file.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class entropy_src_field_alert_pulse_test extends entropy_src_base_test;

  `uvm_component_utils(entropy_src_field_alert_pulse_test)
  `uvm_component_new

  function void configure_env();
    super.configure_env();

    cfg.en_scb                              = 0;
    cfg.dut_cfg.use_invalid_mubi            = 1;
    cfg.dut_cfg.route_software_pct          = 0;
    cfg.dut_cfg.entropy_data_reg_enable_pct = 100;
    cfg.dut_cfg.ht_threshold_scope_pct      = 0;
    cfg.dut_cfg.rng_bit_enable_pct          = 0;
    cfg.dut_cfg.fw_read_pct                 = 100;
    cfg.dut_cfg.fw_over_pct                 = 100;
    cfg.dut_cfg.module_enable_pct           = 0;
    cfg.dut_cfg.fips_enable_pct             = 100;
    cfg.dut_cfg.sw_regupd_pct               = 100;
    cfg.dut_cfg.type_bypass_pct             = 0;
    cfg.dut_cfg.which_invalid_mubi.rand_mode(0);
    cfg.dut_cfg.which_invalid_mubi          = invalid_fips_enable;

    `DV_CHECK_RANDOMIZE_FATAL(cfg)

    `uvm_info(`gfn, $sformatf("%s", cfg.convert2string()), UVM_LOW)
  endfunction
endclass : entropy_src_field_alert_pulse_test
""",
    encoding="utf-8",
)

vseq_file = Path("hw/ip/entropy_src/dv/env/seq_lib/entropy_src_field_alert_pulse_vseq.sv")
vseq_file.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class entropy_src_field_alert_pulse_vseq extends entropy_src_base_vseq;
  `uvm_object_utils(entropy_src_field_alert_pulse_vseq)
  `uvm_object_new

  virtual task pre_start();
    en_auto_alerts_response = 0;
    super.pre_start();
  endtask

  task body();
    string alert_name = "recov_alert";

    super.body();

    wait_alert_trigger(alert_name);
    csr_rd_check(.ptr(ral.recov_alert_sts.fips_enable_field_alert), .compare_value(1'b1));

    drive_alert_rsp_and_check_handshake(alert_name, 0);
    cfg.clk_rst_vif.wait_clks(20);
    `DV_CHECK_EQ(cfg.m_alert_agent_cfg[alert_name].vif.get_alert(), 0)
  endtask
endclass : entropy_src_field_alert_pulse_vseq
""",
    encoding="utf-8",
)

patches = [
    (
        Path("hw/ip/entropy_src/dv/tests/entropy_src_test_pkg.sv"),
        '  `include "entropy_src_alert_test.sv"\n',
        '  `include "entropy_src_alert_test.sv"\n'
        '  `include "entropy_src_field_alert_pulse_test.sv"\n',
        "entropy_src_field_alert_pulse_test.sv",
    ),
    (
        Path("hw/ip/entropy_src/dv/tests/entropy_src_test.core"),
        '      - entropy_src_alert_test.sv: {is_include_file: true}\n',
        '      - entropy_src_alert_test.sv: {is_include_file: true}\n'
        '      - entropy_src_field_alert_pulse_test.sv: {is_include_file: true}\n',
        "entropy_src_field_alert_pulse_test.sv: {is_include_file: true}",
    ),
    (
        Path("hw/ip/entropy_src/dv/env/seq_lib/entropy_src_vseq_list.sv"),
        '`include "entropy_src_alert_vseq.sv"\n',
        '`include "entropy_src_alert_vseq.sv"\n'
        '`include "entropy_src_field_alert_pulse_vseq.sv"\n',
        "entropy_src_field_alert_pulse_vseq.sv",
    ),
    (
        Path("hw/ip/entropy_src/dv/env/entropy_src_env.core"),
        '      - seq_lib/entropy_src_alert_vseq.sv: {is_include_file: true}\n',
        '      - seq_lib/entropy_src_alert_vseq.sv: {is_include_file: true}\n'
        '      - seq_lib/entropy_src_field_alert_pulse_vseq.sv: {is_include_file: true}\n',
        "seq_lib/entropy_src_field_alert_pulse_vseq.sv: {is_include_file: true}",
    ),
    (
        Path("hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson"),
        """    {
      name: entropy_src_err
      uvm_test: entropy_src_intr_test
      uvm_test_seq: entropy_src_err_vseq
    }""",
        """    {
      name: entropy_src_field_alert_pulse
      uvm_test: entropy_src_field_alert_pulse_test
      uvm_test_seq: entropy_src_field_alert_pulse_vseq
    }

    {
      name: entropy_src_err
      uvm_test: entropy_src_intr_test
      uvm_test_seq: entropy_src_err_vseq
    }""",
        "name: entropy_src_field_alert_pulse",
    ),
]

for path, needle, replacement, guard in patches:
    text = path.read_text(encoding="utf-8")
    if guard in text:
        continue
    if needle not in text:
        raise SystemExit(f"failed to patch {path}")
    path.write_text(text.replace(needle, replacement, 1), encoding="utf-8")
PY

  rm -f "${LOG_FILE}"

  set +e
  timeout 1800 ./util/dvsim/dvsim.py \
    hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson \
    -i entropy_src_field_alert_pulse \
    -t vcs \
    --local \
    --purge \
    --max-parallel 1 \
    --fixed-seed 1 \
    --build-seed 1 \
    --no-rerun \
    --scratch-root "${TB_ROOT}/scratch" \
    -v l 2>&1 | tee "${LOG_FILE}"
  local rc="${PIPESTATUS[0]}"

  return "${rc}"
}

set +e
main
rc=$?
set -e

emit_result "${rc}"
exit "${rc}"
