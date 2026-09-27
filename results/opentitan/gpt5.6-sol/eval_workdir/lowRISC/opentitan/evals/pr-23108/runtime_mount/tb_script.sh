#!/bin/bash
set -uo pipefail

cd /home/opentitan

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Ensure the toolchain and Verible stay on PATH in fresh shells.
  source /etc/opentitan_tools_path.sh
fi

TEST_NAME="hmac_wipe_secret"
RUN_DIR="/home/opentitan/.tb_hmac_wipe_secret"
SCRATCH_ROOT="${RUN_DIR}/scratch"
LOG_FILE="${RUN_DIR}/dvsim.log"
BUILD_SEED="30170103562476460183108208532025718695603957360441815475011549460912256789439"
FIXED_SEED="54248253165370120672745917504831843711660919265581552760183996627990757189816"

rm -rf "${RUN_DIR}"
mkdir -p "${RUN_DIR}"

set +e
timeout 1800 ./util/dvsim/dvsim.py hw/ip/hmac/dv/hmac_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --build-seed="${BUILD_SEED}" \
  --fixed-seed="${FIXED_SEED}" \
  --scratch-root "${SCRATCH_ROOT}" \
  2>&1 | tee "${LOG_FILE}"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ "${rc}" -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
elif [[ "${rc}" -eq 124 ]]; then
  echo "TEST: ${TEST_NAME} ... FAIL"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
