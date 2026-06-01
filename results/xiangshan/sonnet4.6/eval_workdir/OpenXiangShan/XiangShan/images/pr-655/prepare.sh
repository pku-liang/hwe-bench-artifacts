#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

cd /home/xiangshan

git reset --hard
git clean -fdx
git checkout 56695d826f653a25b809fecd86caec5a9f2d2b95

# Historical XiangShan submodule URLs under RISCVERS are not anonymously cloneable
# in the base image. Rewrite them to public mirrors before top-level submodule init.
git config -f .gitmodules submodule.rocket-chip.url https://github.com/chipsalliance/rocket-chip.git
git config -f .gitmodules submodule.berkeley-hardfloat.url https://github.com/ucb-bar/berkeley-hardfloat.git
git config -f .gitmodules submodule.block-inclusivecache-sifive.url https://github.com/OpenXiangShan/block-inclusivecache-sifive.git
git config -f .gitmodules submodule.timingScripts.url https://github.com/OpenXiangShan/timingScripts.git
git submodule sync --recursive || true

# Only top-level submodules are needed for this benchmark's Mill build.
git submodule update --init --jobs "${NUM_JOBS}"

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
