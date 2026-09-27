#!/bin/bash
cd /home/opentitan || exit 1
set +e
set -o pipefail

TB_ROOT="/home/opentitan/.tb_pr5830"
RESULTS=()
failures=0
overall_rc=0

rm -rf "$TB_ROOT"
mkdir -p "$TB_ROOT"

ensure_test_patch() {
  if grep -q 'cs_aes_halt_i' hw/ip/csrng/dv/tb.sv \
    && grep -q 'cs_aes_halt_i' hw/ip/entropy_src/dv/tb/tb.sv; then
    return 0
  fi

  # The standardized verify flow is expected to run after applying test.patch.
  patch --forward --silent -p1 < /home/test.patch
}

build_passed() {
  local run_log="$1"

  # dvsim returns non-zero after a successful build on this baseline because
  # premailer rejects loading the local style.css while writing the HTML summary.
  grep -Eq '\[ *build *\]: \[Q: 0, D: 0, P: 1, F: 0, K: 0, T: 1\] 100%' "$run_log"
}

run_build() {
  local test_name="$1"
  local cfg="$2"
  local branch="$3"
  local run_dir="$TB_ROOT/$test_name"
  local run_log="$run_dir/dvsim.log"
  local scratch_root="$run_dir/scratch"

  mkdir -p "$run_dir"

  timeout 1800 ./util/dvsim/dvsim.py "$cfg" \
    -i smoke \
    -t vcs \
    --local \
    --max-parallel 1 \
    --build-only \
    --purge \
    --branch "$branch" \
    --scratch-root "$scratch_root" \
    2>&1 | tee "$run_log"
  local dvsim_rc=${PIPESTATUS[0]}

  if build_passed "$run_log"; then
    RESULTS+=("TEST: ${test_name} ... PASS")
    return 0
  fi

  RESULTS+=("TEST: ${test_name} ... FAIL")
  failures=$((failures + 1))
  overall_rc=$dvsim_rc
  return "$dvsim_rc"
}

if ! ensure_test_patch; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: csrng_standalone_build ... FAIL"
  echo "TEST: entropy_src_standalone_build ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi

run_build "csrng_standalone_build" "hw/ip/csrng/dv/csrng_sim_cfg.hjson" "tb5830-csrng"
run_build "entropy_src_standalone_build" "hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson" "tb5830-entropy-src"

echo "HWE_BENCH_RESULTS_START"
for result in "${RESULTS[@]}"; do
  echo "$result"
done
echo "HWE_BENCH_RESULTS_END"

if [[ $failures -ne 0 ]]; then
  exit "$overall_rc"
fi

exit 0
