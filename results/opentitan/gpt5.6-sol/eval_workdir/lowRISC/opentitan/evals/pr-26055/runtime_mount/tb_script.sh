#!/bin/bash
cd /home/opentitan
set +e

TEST_NAME="keymgr_dpe_smoke_vcs"
SCRATCH_ROOT="/home/opentitan/.tb_keymgr_dpe_smoke"
RUN_LOG="${SCRATCH_ROOT}/dvsim_stdout.log"

rm -rf "${SCRATCH_ROOT}"
mkdir -p "${SCRATCH_ROOT}"

timeout 1700s ./util/dvsim/dvsim.py \
  hw/ip/keymgr_dpe/dv/keymgr_dpe_sim_cfg.hjson \
  -i keymgr_dpe_smoke \
  -t vcs \
  --local \
  --max-parallel 1 \
  --fixed-seed 1 \
  --build-seed 1 \
  --no-rerun \
  --build-timeout-mins 20 \
  --run-timeout-mins 10 \
  --scratch-root "${SCRATCH_ROOT}" \
  --purge \
  2>&1 | tee "${RUN_LOG}"
rc=${PIPESTATUS[0]}

if [[ ${rc} -eq 0 ]]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
fi

exit ${rc}
