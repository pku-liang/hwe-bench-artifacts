#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

cd /home/cva6
git reset --hard
git clean -fdx
git checkout a378b95665ccd43977958a6d868d6336163b827c
git submodule sync --recursive
git submodule update --init --recursive

python -m pip install -U pip PyYAML bitstring

toolchain_dir="/tools/riscv"
toolchain_url="${CVA6_RISCV_TOOLCHAIN_URL:-https://github.com/xpack-dev-tools/riscv-none-elf-gcc-xpack/releases/download/v14.2.0-3/xpack-riscv-none-elf-gcc-14.2.0-3-linux-x64.tar.gz}"
if [[ ! -x "$toolchain_dir/bin/riscv-none-elf-gcc" ]]; then
  echo "[INFO] Installing prebuilt RISC-V toolchain from $toolchain_url"
  rm -rf "$toolchain_dir"
  mkdir -p "$toolchain_dir"
  curl -fLs -o /tmp/cva6-riscv-toolchain.tar.gz "$toolchain_url"
  tar -C "$toolchain_dir" -xf /tmp/cva6-riscv-toolchain.tar.gz --strip-components=1
  rm -f /tmp/cva6-riscv-toolchain.tar.gz
else
  echo "[INFO] Reusing existing RISC-V toolchain at $toolchain_dir"
fi

verilator_script=""
if [[ -f verif/regress/install-verilator.sh ]]; then
  verilator_script="verif/regress/install-verilator.sh"
elif [[ -f ci/install-verilator.sh ]]; then
  verilator_script="ci/install-verilator.sh"
fi

if [[ -z "$verilator_script" ]]; then
  echo "[ERROR] Unable to determine Verilator install script"
  exit 1
fi

required_verilator="$(awk -F'"' '/VERILATOR_HASH=/{print $2; exit}' "$verilator_script")"
if [[ -z "$required_verilator" ]]; then
  required_verilator="$(sed -n 's@.*verilator-\\([^/\" ]*\\)\\.t.*@\\1@p' "$verilator_script" | head -n1)"
fi

if [[ -z "$required_verilator" ]]; then
  echo "[ERROR] Unable to determine required Verilator version from $verilator_script"
  exit 1
fi

selected_verilator_dir="/tools/verilator-$required_verilator"
if [[ ! -x "$selected_verilator_dir/bin/verilator" ]]; then
  echo "[ERROR] Required preinstalled Verilator not found at $selected_verilator_dir"
  exit 1
fi

ln -sfn "$selected_verilator_dir" /tools/verilator

cat > /etc/cva6_tools_path.sh <<'EOF'
export NUM_JOBS="${NUM_JOBS:-4}"
export RISCV=/tools/riscv
export CV_SW_PREFIX="${CV_SW_PREFIX:-riscv-none-elf-}"
export VERILATOR_INSTALL_DIR=/tools/verilator
for d in /tools/verilator/bin /tools/riscv/bin; do
  if [[ -d "$d" ]]; then
    export PATH="$d:$PATH"
  fi
done
for d in /tools/riscv/lib; do
  if [[ -d "$d" ]]; then
    export LIBRARY_PATH="$d${LIBRARY_PATH:+:$LIBRARY_PATH}"
    export LD_LIBRARY_PATH="$d${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
  fi
done
if [[ -d /tools/verilator/include ]]; then
  export C_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"
  export CPLUS_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"
fi
unset VERILATOR_ROOT
unset VERILATOR_BIN
EOF

if ! grep -q "/etc/cva6_tools_path.sh" /etc/cva6_bash_env; then
  echo "source /etc/cva6_tools_path.sh" >> /etc/cva6_bash_env
fi

source /etc/cva6_tools_path.sh
echo "[INFO] Verilator script: $verilator_script"
echo "[INFO] Required Verilator: $required_verilator"
echo "[INFO] Active Verilator: $(verilator --version | head -n1)"
echo "[INFO] Toolchain ready: $(riscv-none-elf-gcc --version | head -n1)"
echo "[INFO] Spike ready: not-installed"

# Stage 5: truncate git history to prevent leakage
cd /home/cva6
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
git rev-parse HEAD > /home/cva6_base_commit.txt
echo "[INFO] Baseline commit: $(cat /home/cva6_base_commit.txt)"

echo "[INFO] Environment preparation complete"
