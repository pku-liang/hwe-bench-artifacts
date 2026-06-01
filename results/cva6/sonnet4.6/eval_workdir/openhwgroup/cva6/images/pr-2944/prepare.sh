#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

cd /home/cva6
git reset --hard
git clean -fdx
git checkout f314dcb136ed373db8332e30a897fa06db4aae43
git submodule sync --recursive
git submodule update --init --recursive

source /etc/cva6_bash_env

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

detect_verilator_script() {
  if [[ -f verif/regress/install-verilator.sh ]]; then
    echo "verif/regress/install-verilator.sh"
  elif [[ -f ci/install-verilator.sh ]]; then
    echo "ci/install-verilator.sh"
  fi
}

detect_verilator_version() {
  local script="$1"
  local version=""
  if [[ -n "$script" ]]; then
    version="$(sed -n 's/.*VERILATOR_HASH="\([^"]*\)".*/\1/p' "$script" | head -n1)"
    if [[ -z "$version" ]]; then
      version="$(sed -n 's@.*verilator-\([0-9][0-9.]*\)\.t.*@\1@p' "$script" | head -n1)"
    fi
  fi
  echo "$version"
}

preinstalled_verilator_dir() {
  case "$1" in
    v5.008|v5.018)
      echo "/tools/verilator-$1"
      ;;
    *)
      return 1
      ;;
  esac
}

fix_verilator_layout() {
  local prefix="$1"
  if [[ -d "$prefix/share/verilator/include" ]]; then
    ln -sfn "$prefix/share/verilator/include" "$prefix/include"
  fi
  if [[ -x "$prefix/share/verilator/bin/verilator_includer" ]]; then
    ln -sfn "$prefix/share/verilator/bin/verilator_includer" "$prefix/bin/verilator_includer"
  fi
}

build_verilator_on_demand() {
  local script="$1"
  local version="$2"
  local prefix="$3"
  if [[ "$script" == "verif/regress/install-verilator.sh" ]]; then
    echo "[INFO] Building Verilator via $script into $prefix"
    export VERILATOR_INSTALL_DIR="$prefix"
    export VERILATOR_BUILD_DIR="/tmp/verilator-build-${version}"
    bash "$script"
    rm -rf "$VERILATOR_BUILD_DIR"
  else
    echo "[INFO] Building Verilator via $script into $prefix"
    mkdir -p /home/cva6/tmp
    export VERILATOR_ROOT="$prefix"
    bash "$script"
    rm -rf /home/cva6/tmp/verilator-*
  fi
  fix_verilator_layout "$prefix"
}

write_tools_env() {
  cat > /etc/cva6_tools_path.sh <<'EOF'
export NUM_JOBS="${NUM_JOBS:-4}"
export RISCV=/tools/riscv
export CV_SW_PREFIX="${CV_SW_PREFIX:-riscv-none-elf-}"
export VERILATOR_INSTALL_DIR=/tools/verilator
export VERILATOR_ROOT=/tools/verilator
export VERILATOR_BIN=verilator_bin
export PATH="/tools/verilator/bin:/tools/riscv/bin:$PATH"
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
EOF
}

verilator_script="$(detect_verilator_script)"
required_verilator="$(detect_verilator_version "$verilator_script")"
if [[ -z "$verilator_script" || -z "$required_verilator" ]]; then
  echo "[ERROR] Unable to determine required Verilator version"
  exit 1
fi

if selected_verilator_dir="$(preinstalled_verilator_dir "$required_verilator" 2>/dev/null)"; then
  if [[ ! -x "$selected_verilator_dir/bin/verilator" ]]; then
    build_verilator_on_demand "$verilator_script" "$required_verilator" "$selected_verilator_dir"
  else
    echo "[INFO] Reusing preinstalled Verilator $required_verilator from $selected_verilator_dir"
    fix_verilator_layout "$selected_verilator_dir"
  fi
else
  selected_verilator_dir="/tools/verilator-$required_verilator"
  if [[ ! -x "$selected_verilator_dir/bin/verilator" ]]; then
    build_verilator_on_demand "$verilator_script" "$required_verilator" "$selected_verilator_dir"
  else
    echo "[INFO] Reusing dynamically installed Verilator from $selected_verilator_dir"
    fix_verilator_layout "$selected_verilator_dir"
  fi
fi

ln -sfn "$selected_verilator_dir" /tools/verilator
write_tools_env

if ! grep -q "/etc/cva6_tools_path.sh" /etc/cva6_bash_env; then
  echo "source /etc/cva6_tools_path.sh" >> /etc/cva6_bash_env
fi

source /etc/cva6_bash_env
source /etc/cva6_tools_path.sh

echo "[INFO] Verilator ready: $(verilator --version | head -n1)"
echo "[INFO] Toolchain ready: $(riscv-none-elf-gcc --version | head -n1)"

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
