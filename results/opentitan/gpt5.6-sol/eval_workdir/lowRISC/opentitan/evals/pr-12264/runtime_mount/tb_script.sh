#!/bin/bash
cd /home/opentitan || exit 1

set +e
set -o pipefail

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  source /etc/opentitan_tools_path.sh
fi
if [[ -f /etc/opentitan_bash_env ]]; then
  source /etc/opentitan_bash_env
fi

SCRATCH_ROOT=/home/opentitan/.tb_pwrmgr_sec_cm
mkdir -p "$SCRATCH_ROOT"

./util/dvsim/dvsim.py hw/ip/pwrmgr/dv/pwrmgr_sim_cfg.hjson \
  -i pwrmgr_sec_cm \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --reseed 1 \
  --local \
  --max-parallel 1 \
  --scratch-root "$SCRATCH_ROOT" \
  --branch tbgen \
  --proj-root /home/opentitan \
  --purge \
  --no-rerun \
  --print-interval 30 2>&1 | tee "$SCRATCH_ROOT/dvsim.log"
rc=${PIPESTATUS[0]}

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: pwrmgr_sec_cm ... PASS"
else
  echo "TEST: pwrmgr_sec_cm ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit $rc
