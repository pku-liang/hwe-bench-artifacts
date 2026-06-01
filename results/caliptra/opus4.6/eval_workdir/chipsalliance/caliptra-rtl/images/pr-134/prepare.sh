#!/bin/bash
set -euo pipefail

cd /home/caliptra-rtl

git reset --hard
git clean -fdx
git checkout bba1ef529e8153192bd1f25d33f9951d8dceb3c7

git submodule sync --recursive || true
git submodule update --init --recursive

verilator_version="v5.044"
riscv_version="v12.1.0"
workflow_file=".github/workflows/build-test-verilator.yml"

if [[ -f "${workflow_file}" ]]; then
  detected_verilator="$(awk -F': ' '/^[[:space:]]+VERILATOR_VERSION:/ {gsub(/["'\'']/, "", $2); print $2; exit}' "${workflow_file}")"
  detected_riscv="$(awk -F': ' '/^[[:space:]]+RISCV_VERSION:/ {gsub(/["'\'']/, "", $2); print $2; exit}' "${workflow_file}")"
  if [[ -n "${detected_verilator}" ]]; then
    verilator_version="${detected_verilator}"
  fi
  if [[ -n "${detected_riscv}" ]]; then
    riscv_version="${detected_riscv}"
  fi
fi

echo "[INFO] Requested Verilator version: ${verilator_version}"
echo "[INFO] Requested RISC-V toolchain version: ${riscv_version}"

if ! command -v verilator >/dev/null 2>&1 || ! verilator --version | head -n1 | grep -q "${verilator_version#v}"; then
  /usr/local/bin/install-verilator-version "${verilator_version}"
fi

if ! command -v riscv64-unknown-elf-gcc >/dev/null 2>&1 || ! riscv64-unknown-elf-gcc --version | head -n1 | grep -q "${riscv_version#v}"; then
  /usr/local/bin/install-caliptra-riscv-toolchain "${riscv_version}"
fi

hash -r

python3 -m pip install -U pip setuptools wheel pyyaml
python3 -m pip show pyyaml >/dev/null

if [[ ! -f tools/scripts/Makefile ]]; then
  echo "[ERROR] tools/scripts/Makefile not found at bba1ef529e8153192bd1f25d33f9951d8dceb3c7"
  exit 1
fi

verilator --version | head -n1
riscv64-unknown-elf-gcc --version | head -n1
python3 --version

python3 <<'PY'
from pathlib import Path

root = Path("/home/caliptra-rtl")
paths = [
    "src/integration/rtl/caliptra_top.sv",
    "src/integration/tb/caliptra_top_tb.sv",
    "src/integration/uvmf_caliptra_top/uvmf_template_output/project_benches/caliptra_top/tb/testbench/hdl_top.sv",
    "src/integration/stimulus/L0_regression.yml",
    "src/integration/rtl/caliptra_reg.h",
    "tools/scripts/reg_doc_gen.sh",
    "src/integration/test_suites/smoke_test_qspi/smoke_test_qspi.c",
    "src/integration/test_suites/smoke_test_qspi/caliptra_isr.h",
    "src/integration/test_suites/smoke_test_uart/smoke_test_uart.c",
    "src/integration/test_suites/smoke_test_uart/caliptra_isr.h",
]

for rel in paths:
    path = root / rel
    if not path.is_file():
        continue
    data = path.read_bytes()
    normalized = data.replace(b"\r\n", b"\n")
    if normalized != data:
        path.write_bytes(normalized)
        print(f"[INFO] Normalized line endings in {rel}")
PY

# Stage 5: truncate git history to prevent leakage
cd /home/caliptra-rtl
echo "[INFO] Truncating git history (remove remotes/extra refs/reflog/unreachable objects)"

cur="$(git symbolic-ref --quiet --short HEAD || true)"
if [[ -z "$cur" ]]; then
  git checkout -B hwe-base
  cur="hwe-base"
fi

git remote | xargs -r -n1 git remote remove
git for-each-ref --format='%(refname)' refs   | awk -v cur="refs/heads/$cur" '$0 != cur'   | xargs -r -n1 -I{} git update-ref -d {}

git branch --unset-upstream || true
git reflog expire --expire=now --all
git gc --prune=now
git fsck --full --no-reflogs --unreachable --dangling

# Clean submodule git metadata (flatten into plain directories)
git submodule absorbgitdirs --recursive || true
rm -rf .git/modules
find . -path '*/.git' \( -type f -o -type l \) -delete

# Commit all working tree changes (prepare_script may have left untracked/modified files).
# This ensures: (1) git reset --hard returns to a clean baseline with all env prep intact,
# (2) git diff $BASE_SHA --cached only captures agent changes, not prepare_script residue.
git add -A
git diff --cached --quiet || git -c user.name=hwe-bench -c user.email=hwe-bench@localhost commit -m "baseline"

# Record baseline commit for runtime scripts (test-run.sh / fix-run.sh)
git rev-parse HEAD > /home/base_commit.txt
echo "[INFO] Baseline commit: $(cat /home/base_commit.txt)"

echo "[INFO] Environment preparation complete"
