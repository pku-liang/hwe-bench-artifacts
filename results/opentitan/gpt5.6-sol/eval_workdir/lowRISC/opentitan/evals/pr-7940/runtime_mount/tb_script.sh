#!/bin/bash
cd /home/opentitan || exit 1

set -u
set -o pipefail
set +e

source /etc/opentitan_tools_path.sh 2>/dev/null || true

TEST_NAME="keymgr_lc_disable_seed_3624933877"
SCRATCH_ROOT="/home/opentitan/.tb_keymgr_lc_disable"

rm -rf "${SCRATCH_ROOT}"

timeout 1800 ./util/dvsim/dvsim.py \
  hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i keymgr_lc_disable \
  -t vcs \
  --fixed-seed 3624933877 \
  --scratch-root "${SCRATCH_ROOT}"
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
