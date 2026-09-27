#!/bin/bash
cd /home/opentitan || exit 1
set +e

TEST_NAME="spi_host_speed_cpha1_seed3577238519"
SCRATCH_ROOT="/home/opentitan/.tb_spi_host_speed"

timeout 1800 ./util/dvsim/dvsim.py \
  hw/ip/spi_host/dv/spi_host_sim_cfg.hjson \
  -i spi_host_speed \
  -t vcs \
  --fixed-seed 3577238519 \
  --build-seed 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --purge
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
