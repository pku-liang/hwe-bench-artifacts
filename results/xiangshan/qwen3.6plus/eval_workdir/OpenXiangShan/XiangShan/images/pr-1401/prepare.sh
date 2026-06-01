#!/bin/bash
set -euo pipefail

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan

configure_git_urls() {
  git config --global --unset-all url.https://github.com/.insteadOf || true
  git config --global --add url.https://github.com/.insteadOf git://github.com/ || true
  git config --global --add url.https://github.com/.insteadOf git@github.com: || true
  git config --local --unset-all url.https://github.com/.insteadOf || true
  git config --local --add url.https://github.com/.insteadOf git://github.com/ || true
  git config --local --add url.https://github.com/.insteadOf git@github.com: || true
}

repair_torture_env() {
  local path="$1"
  if [[ -d "$path" ]]; then
    git -C "$path" config --local --unset-all url.https://github.com/.insteadOf || true
    git -C "$path" config --local --add url.https://github.com/.insteadOf git://github.com/ || true
    git -C "$path" config --local --add url.https://github.com/.insteadOf git@github.com: || true
    git -C "$path" submodule sync --recursive || true
    git -C "$path" submodule update --init --recursive || true
  fi
}

cd /home/xiangshan

git reset --hard
git clean -fdx
git checkout d97210581eb11c608638db8c84b033f1cda64650

configure_git_urls

git submodule sync --recursive || true
git submodule update --init --recursive || true

repair_torture_env rocket-chip/torture
repair_torture_env huancun/rocket-chip/torture

git submodule update --init --recursive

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
