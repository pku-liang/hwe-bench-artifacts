#!/bin/bash
cd /home/opentitan || exit 1
set +e

TEST_NAME="csrng_cmd_stage_sm_local_escalation"
SCRATCH_ROOT="/home/opentitan/.tb_csrng_local"

export PATH="/tools/riscv/bin:/tools/verible/bin:$PATH"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

python - <<'PY'
from pathlib import Path


def patch_once(path_str: str, old: str, new: str) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if new in text:
        return
    if old not in text:
        raise SystemExit(f"failed to patch {path_str}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")


def patch_all(path_str: str, old: str, new: str, count: int) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if old not in text:
        if text.count(new) == count:
            return
        raise SystemExit(f"failed to patch {path_str}")
    if text.count(old) != count:
        raise SystemExit(f"unexpected patch count in {path_str}: {text.count(old)}")
    path.write_text(text.replace(old, new), encoding="utf-8")


patch_once(
    "hw/ip/csrng/dv/tests/csrng_intr_test.sv",
    """    `DV_CHECK_RANDOMIZE_FATAL(cfg)

    `uvm_info("csrng_intr_dbg", $sformatf("%s", cfg.convert2string()), UVM_LOW)
""",
    """    `DV_CHECK_RANDOMIZE_FATAL(cfg)
    cfg.which_err_code = cmd_stage_sm_err;
    cfg.which_app_err_alert = cfg.NHwApps;

    `uvm_info("csrng_intr_dbg", $sformatf("%s", cfg.convert2string()), UVM_LOW)
""",
)

patch_all(
    "hw/ip/csrng/dv/env/csrng_scoreboard.sv",
    "`gmv(ral.fips_force)[app]",
    "((`gmv(ral.fips_force) >> app) & 1'b1)",
    3,
)

patch_once(
    "hw/ip/csrng/dv/env/seq_lib/csrng_err_vseq.sv",
    """      cmd_stage_sm_err, main_sm_err, drbg_gen_sm_err, drbg_updbe_sm_err, drbg_updob_sm_err: begin
        fld = csr.get_field_by_name(fld_name);
        path = cfg.csrng_path_vif.sm_err_path(fld_name.substr(0, last_index-1),
                                              cfg.which_app_err_alert);
        force_path_err(path, 8'b0, fld, 1'b1);
        csr_rd(.ptr(ral.err_code), .value(backdoor_err_code_val));
        cov_vif.cg_err_code_sample(.err_code(backdoor_err_code_val));
      end
""",
    """      cmd_stage_sm_err, main_sm_err, drbg_gen_sm_err, drbg_updbe_sm_err, drbg_updob_sm_err: begin
        logic [csrng_pkg::MainSmStateWidth-1:0] sm_state;
        string sm_state_path;
        fld = csr.get_field_by_name(fld_name);
        path = cfg.csrng_path_vif.sm_err_path(fld_name.substr(0, last_index-1),
                                              cfg.which_app_err_alert);
        sm_state_path = cfg.csrng_path_vif.sm_err_path("main_sm", cfg.which_app_err_alert);
        force_path_err(path, 8'b0, fld, 1'b1);
        csr_rd(.ptr(ral.err_code), .value(backdoor_err_code_val));
        cov_vif.cg_err_code_sample(.err_code(backdoor_err_code_val));
        if (cfg.which_err_code != main_sm_err) begin
          `DV_CHECK(uvm_hdl_read(sm_state_path, sm_state))
          `DV_CHECK_EQ(sm_state, csrng_pkg::MainSmError)
        end
      end
""",
)
PY
patch_rc=$?
if [ "$patch_rc" -ne 0 ]; then
  emit_result "FAIL"
  exit "$patch_rc"
fi

rm -rf "$SCRATCH_ROOT"

timeout 1700s python ./util/dvsim/dvsim.py hw/ip/csrng/dv/csrng_sim_cfg.hjson \
  -i csrng_err \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --reseed 1 \
  --scratch-root "$SCRATCH_ROOT" \
  --branch "$TEST_NAME" \
  --max-parallel 1 \
  --local \
  --build-timeout-mins 20 \
  --run-timeout-mins 10 \
  --no-rerun \
  -v l
rc=$?

if [ "$rc" -eq 0 ]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit "$rc"
