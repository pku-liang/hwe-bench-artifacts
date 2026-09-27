#!/bin/bash
cd /home/opentitan
set +e

TB_NAME="entropy_src_single_lane_fips"
TB_ROOT="/home/opentitan/.tb_entropy_src_single_lane_fips"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TB_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

python - <<'PY'
from pathlib import Path
import re

pkg = Path("/home/opentitan/hw/ip/entropy_src/dv/tests/entropy_src_test_pkg.sv")
sim_cfg = Path("/home/opentitan/hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson")
err_vseq = Path("/home/opentitan/hw/ip/entropy_src/dv/env/seq_lib/entropy_src_err_vseq.sv")

cls = """
class entropy_src_single_lane_fips_test extends entropy_src_base_test;

  `uvm_component_utils(entropy_src_single_lane_fips_test)
  `uvm_component_new

  function void configure_env();
    super.configure_env();

    cfg.en_scb                      = 1;
    cfg.alert_max_delay             = 5;
    cfg.rng_ignores_backpressure    = 1;
    cfg.rng_max_delay               = 1;

    cfg.sim_duration                = 1ms;
    cfg.hard_mtbf                   = -1;
    cfg.soft_mtbf                   = -1;
    cfg.mean_rand_reconfig_time     = -1;
    cfg.mean_rand_csr_alert_time    = -1;
    cfg.max_silent_reconfig_time    = -1;
    cfg.spurious_inject_entropy_pct = 0;

    cfg.otp_en_es_fw_read_pct       = 0;
    cfg.otp_en_es_fw_read_inval_pct = 0;
    cfg.otp_en_es_fw_over_pct       = 0;
    cfg.otp_en_es_fw_over_inval_pct = 0;

    cfg.dut_cfg.preconfig_disable_pct       = 100;
    cfg.dut_cfg.module_enable_pct           = 100;
    cfg.dut_cfg.me_regwen_pct               = 100;
    cfg.dut_cfg.sw_regupd_pct               = 100;
    cfg.dut_cfg.bad_mubi_cfg_pct            = 0;
    cfg.dut_cfg.tight_thresholds_pct        = 0;
    cfg.dut_cfg.default_ht_thresholds_pct   = 100;
    cfg.dut_cfg.ht_threshold_scope_pct      = 0;
    cfg.induce_targeted_transition_pct      = 0;

    cfg.dut_cfg.fips_enable_pct             = 100;
    cfg.dut_cfg.fips_flag_pct               = 100;
    cfg.dut_cfg.rng_fips_pct                = 100;
    cfg.dut_cfg.route_software_pct          = 0;
    cfg.dut_cfg.type_bypass_pct             = 0;
    cfg.dut_cfg.entropy_data_reg_enable_pct = 0;
    cfg.dut_cfg.rng_bit_enable_pct          = 100;
    cfg.dut_cfg.fw_read_pct                 = 0;
    cfg.dut_cfg.fw_over_pct                 = 0;
    cfg.dut_cfg.fw_ov_insert_start_pct      = 0;

    `DV_CHECK_RANDOMIZE_FATAL(cfg)

    cfg.dut_cfg.rng_bit_sel             = 0;
    cfg.dut_cfg.fips_window_size        = 512;
    cfg.dut_cfg.bypass_window_size      = 384;
    cfg.dut_cfg.preconfig_disable       = 1;
    cfg.dut_cfg.sw_regupd               = 1;
    cfg.dut_cfg.me_regwen               = 1;
    cfg.dut_cfg.default_ht_thresholds   = 1;
    cfg.dut_cfg.module_enable           = prim_mubi_pkg::MuBi4True;
    cfg.dut_cfg.fips_enable             = prim_mubi_pkg::MuBi4True;
    cfg.dut_cfg.fips_flag               = prim_mubi_pkg::MuBi4True;
    cfg.dut_cfg.rng_fips                = prim_mubi_pkg::MuBi4True;
    cfg.dut_cfg.route_software          = prim_mubi_pkg::MuBi4False;
    cfg.dut_cfg.type_bypass             = prim_mubi_pkg::MuBi4False;
    cfg.dut_cfg.entropy_data_reg_enable = prim_mubi_pkg::MuBi4False;
    cfg.dut_cfg.rng_bit_enable          = prim_mubi_pkg::MuBi4True;
    cfg.dut_cfg.fw_read_enable          = prim_mubi_pkg::MuBi4False;
    cfg.dut_cfg.fw_over_enable          = prim_mubi_pkg::MuBi4False;
    cfg.dut_cfg.fw_ov_insert_start      = prim_mubi_pkg::MuBi4False;

    `uvm_info(`gfn, $sformatf("%s", cfg.convert2string()), UVM_LOW)
  endfunction
endclass : entropy_src_single_lane_fips_test
"""

entry = """
    {
      name: entropy_src_single_lane_fips
      uvm_test: entropy_src_single_lane_fips_test
      uvm_test_seq: entropy_src_rng_vseq
    }
"""

pkg_text = pkg.read_text(encoding="utf-8")
if "entropy_src_single_lane_fips_test" not in pkg_text:
    pkg.write_text(pkg_text.replace("endpackage\n", cls + "\nendpackage\n"), encoding="utf-8")

sim_text = sim_cfg.read_text(encoding="utf-8")
if "stress_all_test.hjson" in sim_text and "stress_tests.hjson" not in sim_text:
    sim_text = sim_text.replace("stress_all_test.hjson", "stress_tests.hjson")
if "entropy_src_single_lane_fips" not in sim_text:
    anchor = "    {\n      name: entropy_src_stress_all\n"
    sim_text = sim_text.replace(anchor, entry + "\n" + anchor)
sim_cfg.write_text(sim_text, encoding="utf-8")

err_text = err_vseq.read_text(encoding="utf-8")
replacement = """  // Disable assertions that we expect to trigger when injecting errors.\n  // VCS does not allow these package-scope hierarchical references.\n  task assert_off_err();\n  endtask\n"""
err_text = re.sub(
    r"  // Disable assertions that we expect to trigger when injecting errors.*?  endtask\n",
    replacement,
    err_text,
    flags=re.S,
)
err_vseq.write_text(err_text, encoding="utf-8")
PY
patch_rc=$?
if [ $patch_rc -ne 0 ]; then
  emit_result "FAIL"
  exit $patch_rc
fi

rm -rf "${TB_ROOT}"

python util/dvsim/dvsim.py hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson \
  -i "${TB_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --build-timeout-mins 20 \
  --run-timeout-mins 10 \
  --max-parallel 1 \
  --no-rerun \
  --scratch-root "${TB_ROOT}" \
  --local
rc=$?

if [ $rc -eq 0 ]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit $rc
