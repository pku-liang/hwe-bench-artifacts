#!/bin/bash
set -euo pipefail

source /etc/rocket_chip_bash_env || true

export NUM_JOBS="${NUM_JOBS:-4}"
export MAKEFLAGS="-j${NUM_JOBS}"
export JAVA_HOME=/opt/jdk8
export RISCV=/tools/riscv
export VERILATOR_ROOT=/tools/verilator
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/verilator/bin:/tools/riscv/bin:/opt/sbt-current/bin:$PATH"
export COURSIER_CACHE="${COURSIER_CACHE:-/tools/coursier}"
export SBT_BOOT_DIR="${SBT_BOOT_DIR:-/tools/sbt/boot}"
export SBT_GLOBAL_BASE="${SBT_GLOBAL_BASE:-/tools/sbt/global}"
export SBT_IVY_HOME="${SBT_IVY_HOME:-/tools/sbt/ivy}"

cd /home/rocket-chip
git reset --hard
git clean -fdx
git checkout 4eb261c895b7b1ad5d1ae0092c6bf0fcec8addd8

# This reproducer only needs the core Chisel/FIRRTL submodules.
git submodule sync -- chisel3 firrtl hardfloat || true
git submodule update --init chisel3 firrtl hardfloat

if [[ ! -f firrtl/utils/bin/firrtl.jar ]]; then
  (
    cd firrtl
    java -Dsbt.log.noformat=true -Xmx3G -Xss8M -jar /home/rocket-chip/sbt-launch.jar assembly
  )
fi

mkdir -p lib chisel3/lib
cp -f firrtl/utils/bin/firrtl.jar lib/firrtl.jar
cp -f firrtl/utils/bin/firrtl.jar chisel3/lib/firrtl.jar

# Warm the root project's dependencies once at image build time.
java -Dsbt.log.noformat=true -Xmx3G -Xss8M -jar /home/rocket-chip/sbt-launch.jar update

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
