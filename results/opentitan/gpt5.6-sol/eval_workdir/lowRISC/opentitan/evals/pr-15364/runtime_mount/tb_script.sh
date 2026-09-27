#!/bin/bash
cd /home/opentitan || exit 1
set -euo pipefail

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  source /etc/opentitan_tools_path.sh
fi

python - <<'PY'
from pathlib import Path


def ensure_file(path_str: str, content: str) -> None:
    path = Path(path_str)
    path.write_text(content, encoding="utf-8")


def ensure_line_after(path_str: str, anchor: str, addition: str) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if addition.strip() in text:
        return
    if anchor not in text:
        raise SystemExit(f"anchor not found in {path}: {anchor}")
    path.write_text(text.replace(anchor, anchor + "\n" + addition), encoding="utf-8")


def ensure_block_after(path_str: str, anchor: str, block: str) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if block.strip() in text:
        return
    if anchor not in text:
        raise SystemExit(f"anchor not found in {path}: {anchor}")
    path.write_text(text.replace(anchor, anchor + "\n\n" + block), encoding="utf-8")


ensure_file(
    "/home/opentitan/hw/ip/entropy_src/dv/env/seq_lib/entropy_src_corrupted_push_vseq.sv",
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class entropy_src_corrupted_push_vseq extends entropy_src_base_vseq;
  `uvm_object_utils(entropy_src_corrupted_push_vseq)
  `uvm_object_new

  localparam string AlertPath  = "tb.dut.u_entropy_src_core.es_fw_ov_disable_alert";
  localparam string RawPath    = "tb.dut.u_entropy_src_core.main_stage_push_raw";
  localparam string PushPath   = "tb.dut.u_entropy_src_core.main_stage_push";
  localparam string BypassPath = "tb.dut.u_entropy_src_core.es_bypass_mode";
  localparam string FlushPath  = "tb.dut.u_entropy_src_core.sha3_flush_q";

  task pre_start();
    do_entropy_src_init = 0;
    do_interrupt = 0;
    super.pre_start();
  endtask

  task automatic force_bit(string path, bit value);
    if (!uvm_hdl_check_path(path)) begin
      `uvm_fatal(`gfn, $sformatf("HDL path not found: %0s", path))
    end
    `DV_CHECK_FATAL(uvm_hdl_force(path, value))
  endtask

  task automatic release_bit(string path);
    `DV_CHECK_FATAL(uvm_hdl_release(path))
  endtask

  task automatic check_push(bit exp, string label);
    uvm_hdl_data_t value;
    bit observed;
    #0;
    `DV_CHECK_FATAL(uvm_hdl_read(PushPath, value))
    observed = value[0];
    `DV_CHECK_EQ_FATAL(observed, exp,
        $sformatf("%0s expected main_stage_push=%0b, got %0b", label, exp, observed))
    `uvm_info(`gfn, $sformatf("%0s observed main_stage_push=%0b", label, observed), UVM_MEDIUM)
  endtask

  task body();
    wait(!cfg.under_reset);
    cfg.entropy_src_assert_vif.assert_off_err();

    force_bit(BypassPath, 1'b0);
    force_bit(FlushPath, 1'b0);
    force_bit(RawPath, 1'b0);
    force_bit(AlertPath, 1'b0);
    cfg.clk_rst_vif.wait_clks(2);

    force_bit(AlertPath, 1'b1);
    cfg.clk_rst_vif.wait_clks(1);
    force_bit(AlertPath, 1'b0);

    force_bit(RawPath, 1'b1);
    check_push(1'b0, "first post-alert push");
    cfg.clk_rst_vif.wait_clks(1);
    check_push(1'b0, "second post-alert push");
    cfg.clk_rst_vif.wait_clks(1);
    check_push(1'b1, "third post-alert push");

    release_bit(RawPath);
    release_bit(AlertPath);
    release_bit(BypassPath);
    release_bit(FlushPath);
  endtask
endclass
""",
)

ensure_file(
    "/home/opentitan/hw/ip/entropy_src/dv/tests/entropy_src_corrupted_push_test.sv",
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class entropy_src_corrupted_push_test extends entropy_src_base_test;
  `uvm_component_utils(entropy_src_corrupted_push_test)
  `uvm_component_new

  function void configure_env();
    super.configure_env();

    cfg.en_scb = 0;
    cfg.sim_duration = 100us;
    cfg.do_check_ht_diag_pct = 0;

    cfg.otp_en_es_fw_read_pct = 100;
    cfg.otp_en_es_fw_over_pct = 100;

    cfg.dut_cfg.me_regwen_pct = 100;
    cfg.dut_cfg.module_enable_pct = 100;
    cfg.dut_cfg.type_bypass_pct = 100;
    cfg.dut_cfg.fips_enable_pct = 100;
    cfg.dut_cfg.fw_read_pct = 100;
    cfg.dut_cfg.fw_over_pct = 100;

    cfg.mean_rand_reconfig_time = -1.0;
    cfg.mean_rand_csr_alert_time = -1.0;
    cfg.soft_mtbf = -1.0;
    cfg.hard_mtbf = -1.0;

    `DV_CHECK_RANDOMIZE_FATAL(cfg)
  endfunction
endclass
""",
)

ensure_line_after(
    "/home/opentitan/hw/ip/entropy_src/dv/env/entropy_src_env.core",
    "      - seq_lib/entropy_src_fw_ov_vseq.sv: {is_include_file: true}",
    "      - seq_lib/entropy_src_corrupted_push_vseq.sv: {is_include_file: true}",
)

ensure_line_after(
    "/home/opentitan/hw/ip/entropy_src/dv/env/seq_lib/entropy_src_vseq_list.sv",
    '`include "entropy_src_fw_ov_vseq.sv"',
    '`include "entropy_src_corrupted_push_vseq.sv"',
)

ensure_line_after(
    "/home/opentitan/hw/ip/entropy_src/dv/tests/entropy_src_test.core",
    "      - entropy_src_fw_ov_test.sv: {is_include_file: true}",
    "      - entropy_src_corrupted_push_test.sv: {is_include_file: true}",
)

ensure_line_after(
    "/home/opentitan/hw/ip/entropy_src/dv/tests/entropy_src_test_pkg.sv",
    '  `include "entropy_src_fw_ov_test.sv"',
    '  `include "entropy_src_corrupted_push_test.sv"',
)

fw_ov_block = """    {
      name: entropy_src_fw_ov
      uvm_test: entropy_src_fw_ov_test
      uvm_test_seq: entropy_src_rng_vseq
    }"""

new_test_block = """    {
      name: entropy_src_corrupted_push
      uvm_test: entropy_src_corrupted_push_test
      uvm_test_seq: entropy_src_corrupted_push_vseq
    }"""

ensure_block_after(
    "/home/opentitan/hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson",
    fw_ov_block,
    new_test_block,
)
PY

TB_ROOT=/home/opentitan/.tb_entropy_src_corrupted_push

set +e
python ./util/dvsim/dvsim.py hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson \
  -i entropy_src_corrupted_push \
  -t vcs \
  --build-seed 1 \
  --fixed-seed 1 \
  --local \
  --max-parallel 1 \
  --build-timeout-mins 10 \
  --run-timeout-mins 5 \
  --scratch-root "$TB_ROOT" \
  --purge \
  --no-rerun
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: entropy_src_corrupted_push ... PASS"
else
  echo "TEST: entropy_src_corrupted_push ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit $rc
