#!/bin/bash
set -euo pipefail
cd /home/cva6

TEST_NAME="mstatus_sxl_uxl_machine_only"
TB_DIR="/home/cva6/.tb_${TEST_NAME}"
ELF="${TB_DIR}/${TEST_NAME}.elf"
GCC_LOG="${TB_DIR}/gcc.log"
BUILD_LOG="${TB_DIR}/build.log"
RUN_LOG="${TB_DIR}/run.log"

export NUM_JOBS="${NUM_JOBS:-4}"
if [[ -f /etc/cva6_tools_path.sh ]]; then
  source /etc/cva6_tools_path.sh
fi
export RISCV="${RISCV:-/tools/riscv}"
export RISCV_CC="${RISCV_CC:-/tools/riscv/bin/riscv-none-elf-gcc}"
export VERILATOR_INSTALL_DIR="${VERILATOR_INSTALL_DIR:-/tools/verilator}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
unset VERILATOR_BIN
export PATH="/tools/riscv/bin:/tools/verilator/bin:${PATH}"
export LIBRARY_PATH="/tools/riscv/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
export LD_LIBRARY_PATH="/tools/riscv/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export C_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"
export CPLUS_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

if [[ ! -x "${RISCV_CC}" ]]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  echo "Missing RISC-V toolchain: ${RISCV_CC}" >&2
  exit 1
fi

if [[ ! -x /tools/verilator/bin/verilator ]]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  echo "Missing Verilator at /tools/verilator/bin/verilator" >&2
  exit 1
fi

cat > "${TB_DIR}/test.c" <<'EOF'
static inline unsigned long read_mstatus(void) {
  unsigned long value;
  __asm__ volatile("csrr %0, mstatus" : "=r"(value));
  return value;
}

int main(void) {
  unsigned long mstatus = read_mstatus();
  unsigned long sxl = (mstatus >> 34) & 0x3ul;
  unsigned long uxl = (mstatus >> 32) & 0x3ul;
  return (sxl == 0 && uxl == 0) ? 0 : 1;
}
EOF

python3 - <<'PY'
import importlib.util

spec = importlib.util.spec_from_file_location("user_config", "/home/cva6/util/user_config.py")
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
mod.derive_config(
    "/home/cva6/core/include/cv64a6_imafdc_sv39_config_pkg.sv",
    "/home/cva6/core/include/hwconfig_config_pkg.sv",
    [("RVS", "0"), ("RVU", "0")],
)
PY

set +e
"${RISCV_CC}" \
  "${TB_DIR}/test.c" \
  /home/cva6/verif/tests/custom/common/crt.S \
  -I/home/cva6/verif/tests/custom/env \
  -T/home/cva6/config/gen_from_riscv_config/linker/link.ld \
  -static \
  -mcmodel=medany \
  -fvisibility=hidden \
  -nostdlib \
  -nostartfiles \
  -g \
  -march=rv64imac_zicsr_zifencei_zba_zbb_zbs_zbc \
  -mabi=lp64 \
  -lgcc \
  -o "${ELF}" \
  > "${GCC_LOG}" 2>&1
gcc_rc=$?

flow_rc=1
if [[ "${gcc_rc}" -eq 0 ]]; then
  timeout 1200 bash -lc '
    set -e
    if [[ -f /etc/cva6_tools_path.sh ]]; then
      source /etc/cva6_tools_path.sh
    fi
    unset VERILATOR_BIN
    rm -rf /home/cva6/work-ver
    make -C /home/cva6 -j"'"${NUM_JOBS}"'" verilate verilator="verilator --no-timing" target=hwconfig NUM_JOBS="'"${NUM_JOBS}"'" > "'"${BUILD_LOG}"'" 2>&1
    /home/cva6/work-ver/Variane_testharness "'"${ELF}"'" > "'"${RUN_LOG}"'" 2>&1
  '
  flow_rc=$?
fi
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ "${gcc_rc}" -eq 0 && "${flow_rc}" -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [[ "${gcc_rc}" -ne 0 ]]; then
  tail -n 200 "${GCC_LOG}" || true
  exit "${gcc_rc}"
fi

if [[ -f "${RUN_LOG}" ]]; then
  cat "${RUN_LOG}"
elif [[ -f "${BUILD_LOG}" ]]; then
  tail -n 200 "${BUILD_LOG}" || true
fi

exit "${flow_rc}"
