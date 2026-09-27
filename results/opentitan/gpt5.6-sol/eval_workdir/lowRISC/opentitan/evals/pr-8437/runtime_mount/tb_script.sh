#!/bin/bash
set -euo pipefail

cd /home/opentitan || exit 1

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  source /etc/opentitan_tools_path.sh || true
fi

export PATH="$VCS_HOME/bin:$PATH"
SCRATCH_ROOT=/home/opentitan/.tb_pwrmgr_smoke

python - <<'PY'
from pathlib import Path

path = Path("hw/ip/pwrmgr/dv/tb.sv")
text = path.read_text(encoding="utf-8")

needle = """    .rst_slow_ni(rst_slow_n),
    .rst_main_ni(rst_slow_n),

    .tl_i(tl_if.h2d),
"""
replacement = """    .rst_slow_ni(rst_slow_n),
    .rst_main_ni(rst_slow_n),
    .clk_esc_i  (clk),
    .rst_esc_ni (rst_n),

    .tl_i(tl_if.h2d),
"""

if ".clk_esc_i" not in text:
    if needle not in text:
        raise SystemExit("Failed to update hw/ip/pwrmgr/dv/tb.sv")
    text = text.replace(needle, replacement, 1)
    path.write_text(text, encoding="utf-8")
PY

set +e
timeout 1800 ./util/dvsim/dvsim.py hw/ip/pwrmgr/dv/pwrmgr_sim_cfg.hjson \
  -i pwrmgr_smoke \
  -t vcs \
  --fixed-seed 1 \
  --scratch-root "$SCRATCH_ROOT" \
  --max-parallel 1 \
  --purge \
  -v l
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: pwrmgr_smoke ... PASS"
else
  echo "TEST: pwrmgr_smoke ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
