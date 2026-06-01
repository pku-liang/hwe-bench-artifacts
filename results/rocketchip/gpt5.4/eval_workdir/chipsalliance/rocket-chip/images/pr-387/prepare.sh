#!/bin/bash
set -euo pipefail

cd /home/rocket-chip
git reset --hard
git clean -fdx
git checkout b6bc6b7a4d09ef8c9e60506784f2c248d36bf281

# This case only needs the Scala/FIRRTL dependency tree plus the top-level
# optional directories referenced by older rocket-chip builds. Avoid a fully
# recursive submodule checkout because torture/env still uses a dead git:// URL.
git submodule sync --recursive -- \
  chisel3 \
  context-dependent-environments \
  firrtl \
  hardfloat \
  riscv-tools \
  torture || true

git submodule update --init -- \
  chisel3 \
  context-dependent-environments \
  firrtl \
  hardfloat \
  riscv-tools \
  torture

git submodule update --init --recursive -- \
  chisel3 \
  context-dependent-environments \
  firrtl \
  hardfloat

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
