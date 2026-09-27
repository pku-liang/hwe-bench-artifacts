#!/bin/bash
cd /home/opentitan || exit 1
set -uo pipefail

TEST_NAME="rstmgr_smoke_seed_3668265746"
RUN_DIR="/home/opentitan/.tb_rstmgr_smoke_seed_3668265746"
SIM_LOG="$RUN_DIR/dvsim.log"

mkdir -p "$RUN_DIR"
rm -f "$SIM_LOG"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

# Bound the known base-side hang while leaving ample time for the fixed design to finish.
timeout 300 ./util/dvsim/dvsim.py \
  hw/ip/rstmgr/dv/rstmgr_sim_cfg.hjson \
  -i rstmgr_smoke \
  -t vcs \
  --fixed-seed 3668265746 \
  >"$SIM_LOG" 2>&1
rc=$?

cat "$SIM_LOG"

if [ "$rc" -eq 0 ]; then
  emit_result PASS
  exit 0
fi

RUN_LOG="$(find /home/opentitan/scratch/HEAD/rstmgr-sim-vcs -path '*/0.rstmgr_smoke/out/run.log' -print | head -n 1)"
if [ -n "$RUN_LOG" ] && [ -f "$RUN_LOG" ]; then
  echo "[INFO] Tail of runtime log: $RUN_LOG"
  tail -n 40 "$RUN_LOG"
fi

if [ "$rc" -eq 124 ]; then
  echo "[INFO] dvsim hit the 300s timeout window."
fi

emit_result FAIL
exit "$rc"
