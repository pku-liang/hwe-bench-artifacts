#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

BASE_SHA=b2ee5e7d384febd087ded8a2995fda83d8d9cec0
WORKDIR=/home/rocket-chip/.pr542
FESVR_PREFIX="$WORKDIR/fesvr-install"
JOBS=2

export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export VERILATOR_ROOT=/tools/verilator
export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$RISCV/bin:$PATH"
export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:+$JAVA_TOOL_OPTIONS }-XX:+IgnoreUnrecognizedVMOptions"

git checkout -f "$BASE_SHA"
git submodule sync --recursive
git submodule update --init chisel3 firrtl hardfloat riscv-tools
git -C riscv-tools submodule sync --recursive
git -C riscv-tools submodule update --init riscv-fesvr riscv-tests
git -C riscv-tools/riscv-tests submodule sync --recursive
git -C riscv-tools/riscv-tests submodule update --init env

mkdir -p "$WORKDIR"

if grep -q 'const string& name' csrc/verilator.h; then
  sed -i 's/const string& name/const std::string\& name/' csrc/verilator.h
fi

if [ ! -f "$FESVR_PREFIX/lib/libfesvr.so" ] && [ ! -f "$FESVR_PREFIX/lib/libfesvr.a" ]; then
  mkdir -p riscv-tools/riscv-fesvr/build
  (
    cd riscv-tools/riscv-fesvr/build
    ../configure --prefix="$FESVR_PREFIX"
    make -j"$JOBS"
    make install
  )
fi

make -C emulator -j"$JOBS" \
  PROJECT=rocketchip \
  CONFIG=DefaultConfig \
  INSTALLED_VERILATOR="$VERILATOR_ROOT/bin/verilator" \
  CXXFLAGS="-O1 -I$FESVR_PREFIX/include -I/home/rocket-chip/riscv-tools/riscv-fesvr" \
  LDFLAGS="-L$FESVR_PREFIX/lib -Wl,-rpath,$FESVR_PREFIX/lib -lfesvr -lpthread"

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
