#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

cd /home/cva6

# Stage 1: checkout base SHA and submodules.
git reset --hard
git clean -fdx
git checkout 30f8f89ebb84c0f6153979796d1c0cbd65af8eeb
git submodule sync --recursive
git submodule update --init --recursive

# Stage 2: no additional Python packages are required.
echo "[INFO] Python ready: $(python3 --version 2>&1)"

# Stage 3: this direct Verilator testcase does not need a RISC-V toolchain or Spike.
echo "[INFO] RISC-V toolchain not required for this testcase"
echo "[INFO] Spike not required for this testcase"

# Stage 4: detect and select the repository-required Verilator version.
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
    export VERILATOR_INSTALL_DIR="$prefix"
    export VERILATOR_BUILD_DIR="/tmp/verilator-build-${version}"
    bash "$script"
    rm -rf "$VERILATOR_BUILD_DIR"
  else
    mkdir -p /home/cva6/tmp
    export VERILATOR_ROOT="$prefix"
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
  :
else
  selected_verilator_dir="/tools/verilator-$required_verilator"
fi

if [[ ! -x "$selected_verilator_dir/bin/verilator" ]]; then
  echo "[INFO] Building missing Verilator $required_verilator into $selected_verilator_dir"
  build_verilator_on_demand "$verilator_script" "$required_verilator" "$selected_verilator_dir"
else
  echo "[INFO] Reusing Verilator $required_verilator from $selected_verilator_dir"
fi

ln -sfn "$selected_verilator_dir" /tools/verilator
if [[ -d "/tools/verilator/share/verilator/include" ]]; then
  ln -sfn /tools/verilator/share/verilator/include /tools/verilator/include
fi

cat > /etc/cva6_tools_path.sh <<EOF
export NUM_JOBS="${NUM_JOBS}"
export PATH=/tools/verilator/bin:\$PATH
if [[ -d /tools/verilator/include ]]; then
  export C_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd\${C_INCLUDE_PATH:+:\$C_INCLUDE_PATH}"
  export CPLUS_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd\${CPLUS_INCLUDE_PATH:+:\$CPLUS_INCLUDE_PATH}"
fi
EOF

if [[ -f /etc/cva6_bash_env ]] && ! grep -q "/etc/cva6_tools_path.sh" /etc/cva6_bash_env; then
  echo "source /etc/cva6_tools_path.sh" >> /etc/cva6_bash_env
fi

# shellcheck disable=SC1091
source /etc/cva6_tools_path.sh
echo "[INFO] Verilator ready: $(verilator --version | head -n1)"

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
