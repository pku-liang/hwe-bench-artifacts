#!/bin/bash
set -euo pipefail

cd /home/opentitan

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  source /etc/opentitan_tools_path.sh
fi

TEST_NAME="flash_ctrl_host_dir_rd"
TEST_VSEQ="hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_host_dir_rd_vseq.sv"
SEED="${TB_SEED:-1}"
OUT_DIR="/home/opentitan/.tb_${TEST_NAME}"
LOG_FILE="${OUT_DIR}/dvsim.log"

rm -rf "${OUT_DIR}"
mkdir -p "${OUT_DIR}"
: > "${LOG_FILE}"

echo "Restoring ${TEST_VSEQ} from git HEAD before running ${TEST_NAME}." | tee -a "${LOG_FILE}"
git checkout -- "${TEST_VSEQ}" 2>&1 | tee -a "${LOG_FILE}"

set +e
/usr/bin/time -f 'ELAPSED:%e' timeout 1800s ./util/dvsim/dvsim.py \
  hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed "${SEED}" \
  --build-seed "${SEED}" \
  --scratch-root "${OUT_DIR}" \
  --purge \
  --no-rerun \
  -v l \
  2>&1 | tee -a "${LOG_FILE}"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ "${rc}" -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
