#!/bin/bash
cd /home/opentitan || exit 1
set +e

TEST_NAME="sram_ctrl_tl_intg_err"
SCRATCH_ROOT="/home/opentitan/.tb_sram_ctrl_tl_intg_err"

report_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

python - <<'PY'
from pathlib import Path

path = Path("hw/ip/sram_ctrl/dv/env/sram_ctrl_env_cfg.sv")
text = path.read_text(encoding="utf-8")
needle = "    super.initialize(csr_base_addr);\n"
insert = "    tl_intg_alert_fields[ral.status.bus_integ_error] = 1;\n"

if insert not in text:
    if needle not in text:
        raise SystemExit("Failed to find initialize anchor in sram_ctrl_env_cfg.sv")
    text = text.replace(needle, needle + insert, 1)
    path.write_text(text, encoding="utf-8")
PY
prep_rc=$?

if [ "$prep_rc" -ne 0 ]; then
  report_result "FAIL"
  exit "$prep_rc"
fi

rm -rf "$SCRATCH_ROOT"
timeout 1800 python ./util/dvsim/dvsim.py \
  hw/ip/sram_ctrl/dv/sram_ctrl_main_sim_cfg.hjson \
  -i "$TEST_NAME" \
  -t vcs \
  --fixed-seed 1 \
  --local \
  --max-parallel 1 \
  --print-interval 30 \
  --scratch-root "$SCRATCH_ROOT" \
  --purge
rc=$?

if [ "$rc" -eq 0 ]; then
  report_result "PASS"
else
  report_result "FAIL"
fi

exit "$rc"
