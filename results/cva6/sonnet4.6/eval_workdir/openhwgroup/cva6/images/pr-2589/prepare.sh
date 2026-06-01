#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

PREP_DIR=/home/cva6/.prep

cd /home/cva6
git reset --hard
git clean -fdx
git checkout 4f5492d34172fcc4992fa386a2897e2770978288
git submodule sync --recursive
git submodule update --init --recursive
mkdir -p "$PREP_DIR"

echo "[INFO] Python dependencies are not required for this reproducer"
echo "[INFO] RISC-V toolchain is not required for this Verilator-front-end reproducer"
mkdir -p /tools/riscv/bin /tools/riscv/lib /tools/riscv/include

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
    version="$(sed -n 's/.*VERILATOR_HASH=\"\([^\"]*\)\".*/\1/p' "$script" | head -n1)"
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
    export VERILATOR_BUILD_DIR="$PREP_DIR/verilator-build-$version"
    rm -rf "$VERILATOR_BUILD_DIR"
    bash "$script"
    rm -rf "$VERILATOR_BUILD_DIR"
  else
    echo "[INFO] Building Verilator via $script into $prefix"
    export VERILATOR_ROOT="$prefix"
    mkdir -p /home/cva6/tmp
    bash "$script"
    rm -rf /home/cva6/tmp/verilator-*
  fi
  if [[ -d "$prefix/share/verilator/include" ]]; then
    ln -sfn "$prefix/share/verilator/include" "$prefix/include"
  fi
}

verilator_script="$(detect_verilator_script)"
required_verilator="$(detect_verilator_version "$verilator_script")"
if [[ -z "$verilator_script" || -z "$required_verilator" ]]; then
  echo "[ERROR] Unable to determine required Verilator version"
  exit 1
fi

selected_verilator_dir=""
if selected_verilator_dir="$(preinstalled_verilator_dir "$required_verilator" 2>/dev/null)"; then
  if [[ ! -x "$selected_verilator_dir/bin/verilator" ]]; then
    build_verilator_on_demand "$verilator_script" "$required_verilator" "$selected_verilator_dir"
  else
    echo "[INFO] Reusing preinstalled Verilator $required_verilator from $selected_verilator_dir"
  fi
else
  selected_verilator_dir="/tools/verilator-$required_verilator"
  if [[ ! -x "$selected_verilator_dir/bin/verilator" ]]; then
    build_verilator_on_demand "$verilator_script" "$required_verilator" "$selected_verilator_dir"
  else
    echo "[INFO] Reusing dynamically installed Verilator from $selected_verilator_dir"
  fi
fi

ln -sfn "$selected_verilator_dir" /tools/verilator

cat > "$PREP_DIR/cva6_tools_path.sh" <<EOF
export NUM_JOBS="${NUM_JOBS}"
export RISCV=/tools/riscv
export CV_SW_PREFIX="riscv-none-elf-"
export VERILATOR_INSTALL_DIR=${selected_verilator_dir}
export VERILATOR_ROOT=${selected_verilator_dir}
if [[ -d ${selected_verilator_dir}/bin ]]; then
  export PATH="${selected_verilator_dir}/bin:\$PATH"
fi
if [[ -d /tools/riscv/bin ]]; then
  export PATH="/tools/riscv/bin:\$PATH"
fi
if [[ -d ${selected_verilator_dir}/include ]]; then
  export C_INCLUDE_PATH="${selected_verilator_dir}/include:${selected_verilator_dir}/include/vltstd\${C_INCLUDE_PATH:+:\$C_INCLUDE_PATH}"
  export CPLUS_INCLUDE_PATH="${selected_verilator_dir}/include:${selected_verilator_dir}/include/vltstd\${CPLUS_INCLUDE_PATH:+:\$CPLUS_INCLUDE_PATH}"
fi
EOF

source "$PREP_DIR/cva6_tools_path.sh"

echo "[INFO] Verilator ready: $(verilator --version | head -n1)"
echo "[INFO] Toolchain ready: not-required"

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
