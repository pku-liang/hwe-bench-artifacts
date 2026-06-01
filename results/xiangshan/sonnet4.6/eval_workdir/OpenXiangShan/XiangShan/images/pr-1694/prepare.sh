#!/bin/bash
set -euo pipefail

cd /home/xiangshan

BASE_SHA="19747fcc3776d3cf9ef9816e8e4659abc648411d"

# This commit needs a partial submodule checkout because one legacy recursive
# submodule path under rocket-chip/torture/env uses an unreachable git:// URL.
git config --global url.https://github.com/.insteadOf git://github.com/

git checkout -f "$BASE_SHA"
git submodule sync --recursive

git submodule update --init --force difftest fudian huancun ready-to-run rocket-chip

git -C fudian submodule sync --recursive
git -C fudian submodule update --init --force berkeley-softfloat-3 berkeley-testfloat-3

git -C huancun submodule sync --recursive
git -C huancun submodule update --init --force rocket-chip
git -C huancun/rocket-chip submodule sync --recursive
git -C huancun/rocket-chip submodule update --init --force api-config-chipsalliance chisel3 firrtl hardfloat

git -C rocket-chip submodule sync --recursive
git -C rocket-chip submodule update --init --force api-config-chipsalliance hardfloat

rm -rf /home/xiangshan/.hwe-loadunit-replay
rm -f /home/xiangshan/src/test/scala/xiangshan/mem/LoadUnitReplayFromFetch*.scala

# Stage 5: truncate git history to prevent leakage
cd /home/xiangshan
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
