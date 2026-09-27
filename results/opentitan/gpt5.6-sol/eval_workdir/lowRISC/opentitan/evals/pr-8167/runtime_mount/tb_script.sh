#!/bin/bash
set -euo pipefail

cd /home/opentitan

TB_ROOT=/home/opentitan/.tb_rstmgr_dump_capture
LOG="$TB_ROOT/dvsim.log"
mkdir -p "$TB_ROOT"

test_status="FAIL"
results_emitted=0

emit_results() {
  if [[ $results_emitted -ne 0 ]]; then
    return
  fi

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: rstmgr_dump_capture ... ${test_status}"
  echo "HWE_BENCH_RESULTS_END"
  results_emitted=1
}

trap emit_results EXIT

python - <<'PY'
from pathlib import Path

path = Path("hw/ip/rstmgr/dv/env/seq_lib/rstmgr_smoke_vseq.sv")
text = path.read_text(encoding="utf-8")

low_power_old = """    // Send low power entry reset.\n    send_reset(pwrmgr_pkg::LowPwrEntry, rstreqs);\n    csr_rd_check(.ptr(ral.reset_info), .compare_value(32'h2),\n                 .err_msg(\"Expected reset info to indicate low power\"));\n    check_alert_and_cpu_info_after_reset(alert_dump, cpu_dump, 1'b0);\n"""
low_power_new = """    // Send low power entry reset.\n    send_reset(pwrmgr_pkg::LowPwrEntry, rstreqs);\n    csr_rd_check(.ptr(ral.reset_info), .compare_value(32'h2),\n                 .err_msg(\"Expected reset info to indicate low power\"));\n    check_alert_and_cpu_info_after_reset(alert_dump, cpu_dump, 1'b1);\n"""

ndm_old = """    // Send debug reset.\n    send_ndm_reset();\n    csr_rd_check(.ptr(ral.reset_info), .compare_value(32'h4),\n                 .err_msg(\"Expected reset_info to indicate ndm reset\"));\n    check_alert_and_cpu_info_after_reset(alert_dump, cpu_dump, 1'b0);\n"""
ndm_new = """    // Send debug reset.\n    send_ndm_reset();\n    csr_rd_check(.ptr(ral.reset_info), .compare_value(32'h4),\n                 .err_msg(\"Expected reset_info to indicate ndm reset\"));\n    check_alert_and_cpu_info_after_reset(alert_dump, cpu_dump, 1'b1);\n"""

if low_power_old in text:
    text = text.replace(low_power_old, low_power_new)
if ndm_old in text:
    text = text.replace(ndm_old, ndm_new)

path.write_text(text, encoding="utf-8")
PY

set +e
python ./util/dvsim/dvsim.py hw/ip/rstmgr/dv/rstmgr_sim_cfg.hjson \
  -i rstmgr_smoke \
  -t vcs \
  --fixed-seed 1 \
  --reseed 1 \
  --max-parallel 1 \
  --purge \
  --scratch-root "$TB_ROOT" 2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}
set -e

if [[ $rc -eq 0 ]]; then
  test_status="PASS"
else
  test_status="FAIL"
fi

exit $rc
