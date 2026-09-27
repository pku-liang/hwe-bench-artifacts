#!/bin/bash
set -uo pipefail

cd /home/opentitan || exit 1

TEST_NAME="csrng_zero_seed_nist_generate"
TB_ROOT="/home/opentitan/.tb_csrng_zero_seed_nist"
LOG="$TB_ROOT/dvsim.log"
SCRATCH="$TB_ROOT/scratch"

report_and_exit() {
  local status="$1"
  local code="$2"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
  exit "$code"
}

rm -rf "$TB_ROOT"
mkdir -p "$TB_ROOT"

python - <<'PY'
from pathlib import Path

path = Path("/home/opentitan/hw/ip/csrng/dv/env/csrng_env_pkg.sv")
text = path.read_text(encoding="utf-8")
old = """  parameter bit [TL_DW-1:0] [3:0] ZERO_SEED_GENBITS = {32'h0,
                                                       32'h0,
                                                       32'h0,
                                                       32'h7};
"""
new = """  parameter bit [TL_DW-1:0] [3:0] ZERO_SEED_GENBITS = {32'h0,
                                                       32'h0,
                                                       32'h0,
                                                       32'h4};
"""
if new in text:
    pass
elif old in text:
    text = text.replace(old, new, 1)
else:
    raise SystemExit("ZERO_SEED_GENBITS definition not found")
path.write_text(text, encoding="utf-8")
PY
patch_rc=$?
if [ $patch_rc -ne 0 ]; then
  report_and_exit FAIL 1
fi

timeout 1800 python util/dvsim/dvsim.py hw/ip/csrng/dv/csrng_sim_cfg.hjson \
  -i csrng_smoke \
  -t vcs \
  --fixed-seed 1 \
  --local \
  --scratch-root "$SCRATCH" \
  --no-rerun \
  --verbose 2>&1 | tee "$LOG"
cmd_rc=${PIPESTATUS[0]}

if grep -Eq '\[run\]: \[status\] \[csrng:[^]]*: F\]' "$LOG"; then
  report_and_exit FAIL 1
fi

if grep -Eq '\[run\]: \[status\] \[csrng:[^]]*: P\]' "$LOG"; then
  report_and_exit PASS 0
fi

if [ $cmd_rc -eq 124 ]; then
  report_and_exit FAIL 124
fi

report_and_exit FAIL 1
