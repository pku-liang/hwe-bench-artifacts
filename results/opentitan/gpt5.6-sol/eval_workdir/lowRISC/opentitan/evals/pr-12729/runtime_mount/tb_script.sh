#!/bin/bash
cd /home/opentitan || exit 1
set +e
set -o pipefail

TEST_NAME="rstmgr_leaf_rst_cnsty_seed1"
SCRATCH_ROOT="/home/opentitan/.tb_rstmgr_leaf_rst_cnsty_seed1"
RUN_LOG="${SCRATCH_ROOT}/dvsim.log"

rm -rf "${SCRATCH_ROOT}"
mkdir -p "${SCRATCH_ROOT}"

python util/dvsim/dvsim.py hw/ip/rstmgr/dv/rstmgr_sim_cfg.hjson \
  -i rstmgr_leaf_rst_cnsty \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  2>&1 | tee "${RUN_LOG}"
rc=${PIPESTATUS[0]}

if [ "${rc}" -eq 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
fi

exit "${rc}"
