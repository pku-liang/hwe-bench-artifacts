#!/bin/bash
set -euo pipefail

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv

cd /home/rocket-chip

BASE_SHA=ad087dd18d16bd9ae027a1d7f85fe10d09b84821

git checkout -f "$BASE_SHA"

fetch_submodule() {
  local path="$1"
  local slug="$2"
  local sha="$3"

  rm -rf "$path"
  mkdir -p "$path"
  curl -L --fail --retry 5 --retry-delay 2 \
    "https://codeload.github.com/${slug}/tar.gz/${sha}" \
    | tar -xz --strip-components=1 -C "$path"
}

fetch_submodule chisel3 ucb-bar/chisel3 bb12fe7f61d12f51cf5d56b2a66aca0a1234abb3
fetch_submodule firrtl ucb-bar/firrtl cf226360a7681354609779743895d015c3415451
fetch_submodule hardfloat ucb-bar/berkeley-hardfloat dd098501bd6acf074fcd0bb109312adc4d83f9f9

cd /home/rocket-chip/firrtl
java -Dsbt.log.noformat=true -Xmx2G -Xss8M -jar ../sbt-launch.jar publishLocal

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
