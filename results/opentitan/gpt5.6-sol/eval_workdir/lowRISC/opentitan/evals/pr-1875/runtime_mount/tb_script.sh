#!/bin/bash
set -euo pipefail

cd /home/opentitan || exit 1

export PATH="/tools/riscv/bin:/tools/verible/bin:$PATH"

TB_ROOT="/home/opentitan/.tb_hmac_error"
TEST_NAME="hmac_error_seed1"

rm -rf "$TB_ROOT"
mkdir -p "$TB_ROOT"

set +e
/usr/bin/timeout 1800 python util/dvsim/dvsim.py \
  hw/ip/hmac/dv/hmac_sim_cfg.hjson \
  -i hmac_error \
  -t vcs \
  --fixed-seed 1 \
  -r 1 \
  --local \
  -v m \
  -sr "$TB_ROOT"
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit $rc
