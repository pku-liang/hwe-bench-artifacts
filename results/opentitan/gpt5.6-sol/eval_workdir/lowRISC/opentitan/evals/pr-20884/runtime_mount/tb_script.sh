#!/bin/bash
set -u -o pipefail

cd /home/opentitan || exit 1
export PATH="/tools/riscv/bin:/tools/verible/bin:$PATH"

TEST_NAME="pwrmgr_escalation_timeout_persist"
TB_ROOT="/home/opentitan/.tb_pwrmgr_escalation_timeout"
SCRATCH_ROOT="${TB_ROOT}/scratch"
LOG_PATH="${TB_ROOT}/dvsim.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

mkdir -p "${TB_ROOT}"
rm -rf "${SCRATCH_ROOT}"

python - <<'PY'
from pathlib import Path

paths = [
    Path("hw/top_earlgrey/ip_autogen/pwrmgr/dv/env/seq_lib/pwrmgr_escalation_timeout_vseq.sv"),
    Path("hw/ip_templates/pwrmgr/dv/env/seq_lib/pwrmgr_escalation_timeout_vseq.sv"),
]
old = "    // check_stopped_esc_clk(136, 1'b1);\n"
new = "    check_stopped_esc_clk(136, 1'b1);\n"

for path in paths:
    text = path.read_text(encoding="utf-8")
    if new in text:
        continue
    if old not in text:
        raise SystemExit(f"marker not found in {path}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")
PY
prep_rc=$?
if [[ ${prep_rc} -ne 0 ]]; then
  emit_result "FAIL"
  exit "${prep_rc}"
fi

set +e
timeout 1800 ./util/dvsim/dvsim.py \
  hw/top_earlgrey/ip_autogen/pwrmgr/dv/pwrmgr_sim_cfg.hjson \
  -i pwrmgr_escalation_timeout \
  -t vcs \
  --local \
  --fixed-seed 2 \
  --build-seed 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --purge \
  --max-parallel 1 \
  --build-timeout-mins 20 \
  --run-timeout-mins 10 \
  --no-rerun \
  -v m \
  2>&1 | tee "${LOG_PATH}"
rc=${PIPESTATUS[0]}
set -e

if [[ ${rc} -eq 0 ]]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi
exit "${rc}"
