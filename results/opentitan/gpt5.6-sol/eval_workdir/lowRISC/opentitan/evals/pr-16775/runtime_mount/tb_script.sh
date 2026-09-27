#!/bin/bash
if [[ -f /etc/opentitan_bash_env ]]; then
  source /etc/opentitan_bash_env
fi

cd /home/opentitan || exit 1

TEST_NAME="i2c_host_fifo_full_restart"
RUN_DIR="/home/opentitan/.tb_i2c_host_fifo_full_restart"
LOG="$RUN_DIR/dvsim.log"

mkdir -p "$RUN_DIR"
rm -rf /home/opentitan/scratch

set +e
timeout 1800 ./util/dvsim/dvsim.py hw/ip/i2c/dv/i2c_sim_cfg.hjson \
  -i i2c_host_fifo_full \
  -t vcs \
  --fixed-seed 697054528 \
  --build-seed 697054528 \
  -v m 2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
