#!/bin/bash
set -euo pipefail

cd /home/opentitan
if [[ -f /etc/opentitan_tools_path.sh ]]; then
  source /etc/opentitan_tools_path.sh
fi

set +e
timeout 1800 ./util/dvsim/dvsim.py hw/ip/spi_host/dv/spi_host_sim_cfg.hjson \
  -i spi_host_csr_mem_rw_with_rand_reset \
  -t vcs \
  --build-seed 2930650901 \
  --fixed-seed 2930650901 \
  --scratch-root /home/opentitan/.tb_spi_host_rand_reset \
  --purge
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ "$rc" -eq 0 ]]; then
  echo "TEST: spi_host_csr_mem_rw_with_rand_reset ... PASS"
else
  echo "TEST: spi_host_csr_mem_rw_with_rand_reset ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
