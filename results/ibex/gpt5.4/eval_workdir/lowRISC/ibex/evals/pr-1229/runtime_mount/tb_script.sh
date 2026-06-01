#!/bin/bash
cd /home/ibex || exit 1

export PATH="/opt/micromamba/envs/ibex/bin:/opt/micromamba/condabin:$PATH"
export USER_CPPFLAGS="-I/opt/micromamba/envs/ibex/include"
export USER_LDFLAGS="-L/opt/micromamba/envs/ibex/lib"

set -uo pipefail
set +e

TEST_BUILD="simple_system_verilator_build"
TEST_TRACER="tracer_unused_without_suppression"
TB_DIR="/home/ibex/.tb_pr1229_verilator_warnings"
BUILD_LOG="${TB_DIR}/simple_system_build.log"
TRACER_LOG="${TB_DIR}/tracer_lint.log"

rm -rf "${TB_DIR}" build
mkdir -p "${TB_DIR}"

timeout 1200s fusesoc --cores-root=. run --target=sim --setup --build \
  lowrisc:ibex:ibex_simple_system > "${BUILD_LOG}" 2>&1
build_rc=$?

cat > "${TB_DIR}/ibex_pkg_unused_only.vlt" <<'EOF'
`verilator_config
lint_off -rule UNUSED -file "*rtl/ibex_pkg.sv"
EOF

verilator -E -P -sv rtl/ibex_tracer_pkg.sv | \
  sed '/verilator[[:space:]]\+lint_/d' > "${TB_DIR}/ibex_tracer_pkg_stripped.sv"
pp_pkg_rc=$?
verilator -E -P -sv rtl/ibex_tracer.sv | \
  sed '/verilator[[:space:]]\+lint_/d' > "${TB_DIR}/ibex_tracer_stripped.sv"
pp_tracer_rc=$?

if [ "${pp_pkg_rc}" -eq 0 ] && [ "${pp_tracer_rc}" -eq 0 ]; then
  timeout 300s verilator --lint-only -Wall -Werror-UNUSED -Wno-DECLFILENAME \
    --top-module ibex_tracer \
    "${TB_DIR}/ibex_pkg_unused_only.vlt" \
    rtl/ibex_pkg.sv \
    "${TB_DIR}/ibex_tracer_pkg_stripped.sv" \
    "${TB_DIR}/ibex_tracer_stripped.sv" \
    > "${TRACER_LOG}" 2>&1
  tracer_rc=$?
else
  tracer_rc=1
  {
    echo "Failed to preprocess tracer sources."
    echo "ibex_tracer_pkg.sv rc=${pp_pkg_rc}"
    echo "ibex_tracer.sv rc=${pp_tracer_rc}"
  } > "${TRACER_LOG}"
fi

if [ "${build_rc}" -ne 0 ]; then
  cat "${BUILD_LOG}"
fi

if [ "${tracer_rc}" -ne 0 ]; then
  cat "${TRACER_LOG}"
fi

echo "HWE_BENCH_RESULTS_START"
if [ "${build_rc}" -eq 0 ]; then
  echo "TEST: ${TEST_BUILD} ... PASS"
else
  echo "TEST: ${TEST_BUILD} ... FAIL"
fi

if [ "${tracer_rc}" -eq 0 ]; then
  echo "TEST: ${TEST_TRACER} ... PASS"
else
  echo "TEST: ${TEST_TRACER} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ "${build_rc}" -eq 0 ] && [ "${tracer_rc}" -eq 0 ]; then
  exit 0
fi

exit 1
