#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

# Stage 1: checkout base_sha in a clean workspace (+submodules)
cd /home/cva6
git reset --hard
git clean -fdx
git checkout 86a80f0eaa4ddbe79360a817f3fd332c6a8e3c09
git submodule sync --recursive
git submodule update --init --recursive

# Stage 2: install the minimal Python deps needed by verif/sim/cva6.py
python -m pip install -U pip PyYAML bitstring

# Stage 3: install a prebuilt RISC-V toolchain instead of building GCC from source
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

# Stage 4: select repo-required Verilator, persist tool env vars, then build Spike dynamically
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
  if [[ -d "$prefix/share/verilator/include" ]]; then
    ln -sfn "$prefix/share/verilator/include" "$prefix/include"
  fi
}

detect_spike_script() {
  if [[ -f verif/regress/install-spike.sh ]]; then
    echo "verif/regress/install-spike.sh"
  elif [[ -f ci/install-spike.sh ]]; then
    echo "ci/install-spike.sh"
  fi
}

write_tools_env() {
  local spike_dir="$1"
  cat > /etc/cva6_tools_path.sh <<EOF
export NUM_JOBS="${NUM_JOBS}"
export RISCV=/tools/riscv
export CV_SW_PREFIX="\${CV_SW_PREFIX:-riscv-none-elf-}"
export VERILATOR_INSTALL_DIR=/tools/verilator
export VERILATOR_ROOT=/tools/verilator
export VERILATOR_BIN=/tools/verilator/bin/verilator_bin
export SPIKE_INSTALL_DIR=${spike_dir}
export SPIKE_PATH=${spike_dir}/bin
for d in /tools/verilator/bin /tools/riscv/bin ${spike_dir}/bin; do
  if [[ -d "\$d" ]]; then
    export PATH="\$d:\$PATH"
  fi
done
for d in ${spike_dir}/lib /tools/riscv/lib; do
  if [[ -d "\$d" ]]; then
    export LIBRARY_PATH="\$d\${LIBRARY_PATH:+:\$LIBRARY_PATH}"
    export LD_LIBRARY_PATH="\$d\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
  fi
done
if [[ -d /tools/verilator/include ]]; then
  export C_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd\${C_INCLUDE_PATH:+:\$C_INCLUDE_PATH}"
  export CPLUS_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd\${CPLUS_INCLUDE_PATH:+:\$CPLUS_INCLUDE_PATH}"
fi
EOF
}

verilator_script="$(detect_verilator_script)"
required_verilator="$(detect_verilator_version "$verilator_script")"
if [[ -z "$verilator_script" || -z "$required_verilator" ]]; then
  echo "[ERROR] Unable to determine required Verilator version"
  exit 1
fi

selected_verilator_dir=""
if selected_verilator_dir="$(preinstalled_verilator_dir "$required_verilator" 2>/dev/null)"; then
  if [[ -x "$selected_verilator_dir/bin/verilator" ]]; then
    echo "[INFO] Reusing preinstalled Verilator $required_verilator from $selected_verilator_dir"
  else
    build_verilator_on_demand "$verilator_script" "$required_verilator" "$selected_verilator_dir"
  fi
else
  selected_verilator_dir="/tools/verilator-$required_verilator"
  if [[ -x "$selected_verilator_dir/bin/verilator" ]]; then
    echo "[INFO] Reusing dynamically installed Verilator from $selected_verilator_dir"
  else
    build_verilator_on_demand "$verilator_script" "$required_verilator" "$selected_verilator_dir"
  fi
fi

ln -sfn "$selected_verilator_dir" /tools/verilator

spike_script="$(detect_spike_script)"
selected_spike_dir="/tools/spike"
if [[ "$spike_script" == "ci/install-spike.sh" ]]; then
  selected_spike_dir="/tools/riscv"
fi

write_tools_env "$selected_spike_dir"
if ! grep -q "/etc/cva6_tools_path.sh" /etc/cva6_bash_env; then
  echo "source /etc/cva6_tools_path.sh" >> /etc/cva6_bash_env
fi
source /etc/cva6_tools_path.sh

if [[ -n "$spike_script" ]]; then
  if [[ "$spike_script" == "verif/regress/install-spike.sh" ]]; then
    if [[ ! -x "/tools/spike/bin/spike" || ! -x "/tools/spike/bin/spike-dasm" ]]; then
      echo "[INFO] Building Spike via $spike_script"
      rm -rf verif/core-v-verif/vendor/riscv/riscv-isa-sim/build
      export SPIKE_INSTALL_DIR=/tools/spike
      bash "$spike_script"
    else
      echo "[INFO] Reusing existing Spike install at /tools/spike"
    fi
  else
    if [[ ! -x "/tools/riscv/bin/spike" || ! -x "/tools/riscv/bin/spike-dasm" ]]; then
      echo "[INFO] Building Spike via $spike_script"
      export RISCV=/tools/riscv
      bash "$spike_script"
    else
      echo "[INFO] Reusing existing Spike install under /tools/riscv"
    fi
    ln -sfn /tools/riscv /tools/spike
    selected_spike_dir="/tools/spike"
  fi
else
  echo "[INFO] No repo-provided Spike install script for this commit"
fi

write_tools_env "$selected_spike_dir"
source /etc/cva6_tools_path.sh

echo "[INFO] Verilator ready: $(verilator --version | head -n1)"
echo "[INFO] Toolchain ready: $(riscv-none-elf-gcc --version | head -n1)"
if command -v spike >/dev/null 2>&1; then
  echo "[INFO] Spike ready: $(spike --version | head -n1 || true)"
else
  echo "[INFO] Spike ready: not-installed"
fi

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
