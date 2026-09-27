#!/bin/bash

cd /home/opentitan || exit 1
set +e
set -o pipefail

if [[ -f /etc/opentitan_bash_env ]]; then
  # Ensure the prepared micromamba environment is active at runtime.
  source /etc/opentitan_bash_env
fi
if [[ -f /etc/opentitan_tools_path.sh ]]; then
  source /etc/opentitan_tools_path.sh
fi

export PATH=/tools/riscv/bin:/tools/verible/bin:$PATH
export PATH="/opt/micromamba/envs/opentitan/bin:${PATH}"

TEST_NAME="flash_ctrl_ro_derr_shared_scrambler"
SEED="28896645993018003030575529967580815634373933010200160736792270883106218439223"
TB_DIR="/home/opentitan/.tb_flash_ctrl_ro_derr_shared_scrambler"
LOG="${TB_DIR}/dvsim.log"

mkdir -p "$TB_DIR"

PYTHON_BIN="$(command -v python || command -v python3 || true)"

if [[ -z "$PYTHON_BIN" ]]; then
  echo "[ERROR] Missing Python interpreter after OpenTitan environment setup" | tee "$LOG"
  rc=1
else
  timeout 1800 "$PYTHON_BIN" ./util/dvsim/dvsim.py \
    hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson \
    -i flash_ctrl_ro_derr \
    -t vcs \
    --purge \
    --fixed-seed "$SEED" \
    2>&1 | tee "$LOG"
  rc=${PIPESTATUS[0]}
fi

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
