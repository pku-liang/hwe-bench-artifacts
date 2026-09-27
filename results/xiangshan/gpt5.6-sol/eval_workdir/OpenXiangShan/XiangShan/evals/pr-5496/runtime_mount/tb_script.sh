#!/bin/bash
set -u -o pipefail

cd /home/xiangshan || exit 2

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:$PATH"
if [ -z "${MILL_VERSION:-}" ] && [ -f .mill-version ]; then
  export MILL_VERSION
  MILL_VERSION="$(cat .mill-version)"
fi

TEST_NAME="kunminghuv2minimalconfig-verilog"
RESULT_EMITTED=0
LAST_LOG=""

cleanup_build() {
  rm -rf build out
}

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  if [ "$status" -eq 0 ]; then
    echo "TEST: $TEST_NAME ... PASS"
  else
    echo "TEST: $TEST_NAME ... FAIL"
  fi
  echo "HWE_BENCH_RESULTS_END"
  RESULT_EMITTED=1
}

print_last_log_tail() {
  if [ -n "$LAST_LOG" ] && [ -f "$LAST_LOG" ]; then
    echo "Last 40 log lines from $LAST_LOG:"
    tail -n 40 "$LAST_LOG"
  fi
}

on_exit() {
  local status="$1"
  if [ "$RESULT_EMITTED" -eq 0 ]; then
    echo "tb_script_fixed.sh exited unexpectedly with status $status"
    print_last_log_tail
    emit_result "$status"
  fi
}

trap 'on_exit $?' EXIT

is_timeout_status() {
  case "$1" in
    124|137|143)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

run_attempt() {
  local attempt="$1"
  local timeout_secs="$2"
  local log_file="$3"

  LAST_LOG="$log_file"
  echo "Running attempt $attempt with timeout ${timeout_secs}s"
  timeout --kill-after=60 "$timeout_secs" \
    make -j1 TIME_CMD= verilog CONFIG=KunminghuV2MinimalConfig 2>&1 | tee "$log_file"
  return "${PIPESTATUS[0]}"
}

run_reproducer() {
  local log_dir
  local status

  log_dir="$(mktemp -d /tmp/pr-5496-tb.XXXXXX)"

  cleanup_build
  run_attempt 1 1200 "$log_dir/attempt1.log"
  status=$?
  if [ "$status" -eq 0 ]; then
    return 0
  fi

  if is_timeout_status "$status"; then
    echo "Attempt 1 ended with timeout-related status $status; retrying once without cleaning build artifacts."
    run_attempt 2 1800 "$log_dir/attempt2.log"
    return $?
  fi

  return "$status"
}

run_reproducer
status=$?

if [ "$status" -ne 0 ]; then
  print_last_log_tail
fi

emit_result "$status"
exit "$status"
