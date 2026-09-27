#!/bin/bash
cd /home/opentitan || exit 1

source /etc/opentitan_tools_path.sh >/dev/null 2>&1 || true

set +e
timeout 1800 ./util/dvsim/dvsim.py hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson \
  -i entropy_src_rng \
  -t vcs \
  --fixed-seed 1 \
  --scratch-root /home/opentitan/.tb_entropy_src_rng_repro \
  --local \
  --purge \
  --no-rerun \
  -v l
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: entropy_src_rng_disable_stats ... PASS"
else
  echo "TEST: entropy_src_rng_disable_stats ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
