#!/bin/bash
set -euo pipefail

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export RISCV_HOME=/tools/riscv
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export MILL_VERSION=0.9.8
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/mill/bin:$RISCV_HOME/bin:$PATH"

cd /home/xiangshan
git reset --hard
git clean -fdx

if ! git cat-file -e f2275e9c5b04997cd494ca44164dc626e846e88b^{commit} 2>/dev/null; then
  git fetch --no-tags --depth=5000 origin pull/2195/head:refs/remotes/origin/pr-2195
fi

git checkout f2275e9c5b04997cd494ca44164dc626e846e88b
git submodule sync --recursive || true
git submodule update --init --recursive

/usr/local/bin/install-mill-version "$MILL_VERSION" >/dev/null 2>&1 || true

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
