#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

git reset --hard
git clean -fdx
git checkout 224b91fc18761e7f6fa13831ac1cc46a36abec8e
git submodule sync --recursive || true
git submodule update --init --recursive

LOCAL_ROOT=/home/rocket-chip/.local
MILL_VERSION=0.11.7
FIRTOOL_VERSION=1.38.0
MILL_BIN="$LOCAL_ROOT/bin/mill"
FIRTOOL_ROOT="$LOCAL_ROOT/tools/firtool-$FIRTOOL_VERSION"
VERILATOR_FIX_ROOT="$LOCAL_ROOT/verilator-fixed"

mkdir -p "$LOCAL_ROOT/bin" "$LOCAL_ROOT/tools"

if [ ! -x "$MILL_BIN" ]; then
  curl -L "https://github.com/com-lihaoyi/mill/releases/download/$MILL_VERSION/$MILL_VERSION" -o "$MILL_BIN"
  chmod +x "$MILL_BIN"
fi

if [ ! -x "$FIRTOOL_ROOT/bin/firtool" ]; then
  rm -rf "$FIRTOOL_ROOT"
  curl -L "https://github.com/llvm/circt/releases/download/firtool-$FIRTOOL_VERSION/firrtl-bin-ubuntu-20.04.tar.gz" | tar -xz -C "$LOCAL_ROOT/tools"
fi

if [ ! -x "$VERILATOR_FIX_ROOT/bin/verilator_includer" ]; then
  rm -rf "$VERILATOR_FIX_ROOT"
  mkdir -p "$VERILATOR_FIX_ROOT/bin"
  ln -snf /tools/verilator/include "$VERILATOR_FIX_ROOT/include"
  for tool in verilator verilator_bin verilator_bin_dbg verilator_coverage verilator_coverage_bin_dbg verilator_gantt verilator_profcfunc; do
    ln -snf "/tools/verilator/bin/$tool" "$VERILATOR_FIX_ROOT/bin/$tool"
  done
  curl -L "https://raw.githubusercontent.com/verilator/verilator/v4.210/bin/verilator_includer" -o "$VERILATOR_FIX_ROOT/bin/verilator_includer"
  chmod +x "$VERILATOR_FIX_ROOT/bin/verilator_includer"
fi

# Stage 5: truncate git history to prevent leakage
cd /home/rocket-chip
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
