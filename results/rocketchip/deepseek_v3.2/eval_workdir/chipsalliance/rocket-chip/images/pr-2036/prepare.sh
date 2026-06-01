#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

cd /home/rocket-chip

git checkout -f 8bcff9eb86fb10833b4de42d778a65f9f85fceef
git submodule sync --recursive || true
git submodule update --init chisel3 firrtl hardfloat

FESVR_DIR=/home/rocket-chip/.deps/riscv-fesvr
FESVR_COMMIT=21e48156e8dc2d0ac53bee50c72b022f95529651

mkdir -p /home/rocket-chip/.deps
if [ ! -d "${FESVR_DIR}/.git" ]; then
  git init "${FESVR_DIR}"
  git -C "${FESVR_DIR}" remote add origin https://github.com/riscv/riscv-fesvr.git
fi

git -C "${FESVR_DIR}" fetch --depth 1 origin "${FESVR_COMMIT}"
git -C "${FESVR_DIR}" checkout -f FETCH_HEAD

if ! grep -q 'stdexcept' "${FESVR_DIR}/fesvr/dtm.cc"; then
  sed -i '2i #include <stdexcept>' "${FESVR_DIR}/fesvr/dtm.cc"
fi

mkdir -p "${FESVR_DIR}/build"
cd "${FESVR_DIR}/build"
../configure --prefix=/home/rocket-chip/.hwe-tools/fesvr --target=riscv64-unknown-elf
make -j"${NUM_JOBS}" libfesvr.so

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
