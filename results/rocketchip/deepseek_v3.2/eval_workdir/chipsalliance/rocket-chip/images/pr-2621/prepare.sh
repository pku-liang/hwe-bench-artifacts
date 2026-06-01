#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
export VERILATOR_ROOT=/tools/verilator
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export SBT_OPTS="${SBT_OPTS:+$SBT_OPTS }-Dsbt.log.noformat=true"

BASE_SHA=cfa1d63a2fcc65f3a1fdb03f3478254cd318e60d

# Older torture submodules are not needed for this Scala API reproducer and
# can fail to initialize in this environment.
git config --global url.https://github.com/.insteadOf git://github.com/

git checkout --detach "$BASE_SHA"
git reset --hard "$BASE_SHA"
git clean -ffd

git submodule sync --recursive
git submodule deinit -f --all || true
rm -rf api-config-chipsalliance chisel3 firrtl hardfloat torture \
  .git/modules/api-config-chipsalliance .git/modules/chisel3 \
  .git/modules/firrtl .git/modules/hardfloat .git/modules/torture
git submodule update --init api-config-chipsalliance chisel3 firrtl hardfloat

(
  cd firrtl
  sbt publishLocal
)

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
