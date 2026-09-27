#!/bin/bash
cd /home/opentitan || exit 1
set +e

TEST_NAME="entropy_src_rng_max_rate_seed_52719330572346168348803508491307307099287013464460386850938618140576376595942"
SEED="52719330572346168348803508491307307099287013464460386850938618140576376595942"
SCRATCH_ROOT="/home/opentitan/.tb_entropy_src_rng_max_rate_seed1"

timeout -k 30s 1800s \
  python util/dvsim/dvsim.py hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson \
    -i entropy_src_rng_max_rate \
    -t vcs \
    --fixed-seed "${SEED}" \
    --build-seed "${SEED}" \
    --local -mp 1 --purge --no-rerun \
    --build-timeout-mins 20 --run-timeout-mins 20 \
    -sr "${SCRATCH_ROOT}" -br mswe
rc=$?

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
