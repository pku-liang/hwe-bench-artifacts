#!/bin/bash
set -euo pipefail

cd /home/opentitan

WORK_DIR=/home/opentitan/.tb_flash_ctrl_host_dir_rd
LOG_FILE="$WORK_DIR/dvsim.log"

mkdir -p "$WORK_DIR"

set +e
timeout 1800 ./util/dvsim/dvsim.py \
  hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson \
  -i flash_ctrl_host_dir_rd \
  -t vcs \
  --fixed-seed 1 \
  --purge \
  2>&1 | tee "$LOG_FILE"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: flash_ctrl_host_dir_rd ... PASS"
else
  echo "TEST: flash_ctrl_host_dir_rd ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
