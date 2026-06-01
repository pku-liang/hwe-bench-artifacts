#!/bin/bash
cd /home/cva6 || exit 1

set +e

if [ -f /home/cva6/.prep/cva6_tools_path.sh ]; then
  source /home/cva6/.prep/cva6_tools_path.sh
fi

TB_DIR=/home/cva6/.tb_nrpmpentries0
MAKE_PN_ERR="$TB_DIR/make_pn.err"
CMD_FILE="$TB_DIR/verilate_cmd.txt"
BUILD_LOG="$TB_DIR/verilate.log"
TEST_NAME=verilate_cv32a6_ima_sv32_fpga_nrpmpentries0

rm -rf "$TB_DIR" /home/cva6/work-ver
mkdir -p "$TB_DIR"

export CVA6_REPO_DIR=/home/cva6
export TARGET_CFG=cv32a6_ima_sv32_fpga
export HPDCACHE_DIR=/home/cva6/core/cache_subsystem/hpdcache
export RISCV="${RISCV:-/tools/riscv}"
export SPIKE_INSTALL_DIR="${SPIKE_INSTALL_DIR:-/tools/spike}"
export VERILATOR_INSTALL_DIR="${VERILATOR_INSTALL_DIR:-/tools/verilator}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-$VERILATOR_INSTALL_DIR}"
export PATH="$VERILATOR_INSTALL_DIR/bin:$PATH"
export PRELOAD=1

has_bug_signature() {
  grep -Eq 'core/csr_regfile\.sv:.*bit range: \[-1:0\]' "$BUILD_LOG" \
    || grep -Eq 'core/csr_regfile\.sv:.*Range extract has backward bit ordering' "$BUILD_LOG"
}

verilator_cmd="$(
  make -pn target=cv32a6_ima_sv32_fpga 2>"$MAKE_PN_ERR" \
    | sed -n 's/^verilate_command := //p' \
    | head -n 1
)"

if [ -z "$verilator_cmd" ]; then
  rc=1
  {
    echo "[ERROR] Failed to extract verilate_command from Makefile."
    if [ -s "$MAKE_PN_ERR" ]; then
      echo "[INFO] make -pn stderr:"
      cat "$MAKE_PN_ERR"
    fi
  } >"$BUILD_LOG"
else
  printf '%s\n' "$verilator_cmd" >"$CMD_FILE"
  timeout 1200s bash -lc "$verilator_cmd" >"$BUILD_LOG" 2>&1
  rc=$?
fi

if [ "$rc" -eq 0 ] && has_bug_signature; then
  bug_matches="$(
    grep -En 'core/csr_regfile\.sv:.*bit range: \[-1:0\]|core/csr_regfile\.sv:.*Range extract has backward bit ordering' "$BUILD_LOG"
  )"
  {
    echo "[ERROR] Detected csr_regfile PMP zero-entry elaboration bug signature."
    echo "[INFO] Matching warnings:"
    printf '%s\n' "$bug_matches"
  } >>"$BUILD_LOG"
  rc=1
fi

if [ "$rc" -ne 0 ]; then
  if [ -s "$MAKE_PN_ERR" ]; then
    echo "[INFO] make -pn stderr tail:"
    tail -n 40 "$MAKE_PN_ERR"
  fi
  if [ -s "$BUILD_LOG" ]; then
    echo "[INFO] Verilator log tail:"
    tail -n 120 "$BUILD_LOG"
  fi
fi

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
