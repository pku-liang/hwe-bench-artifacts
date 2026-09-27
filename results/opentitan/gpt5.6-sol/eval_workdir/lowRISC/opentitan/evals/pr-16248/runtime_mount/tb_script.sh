#!/bin/bash
cd /home/opentitan
set +e

TEST_NAME="keymgr_lc_disable_seed8"
TB_DIR="/home/opentitan/.tb_keymgr_lc_disable_seed8"
LOG="$TB_DIR/dvsim.log"

if [ -f /home/opentitan/.git/opentitan_tools_path.sh ]; then
  source /home/opentitan/.git/opentitan_tools_path.sh
fi

mkdir -p "$TB_DIR"

./util/dvsim/dvsim.py hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i keymgr_lc_disable \
  -t vcs \
  --local \
  --purge \
  --build-seed 1 \
  --fixed-seed 8 \
  -v l 2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}

if [ "$rc" -eq 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
fi

exit "$rc"
