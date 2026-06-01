#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"
export MAKEFLAGS="-j${NUM_JOBS}"
export ROCKETCHIP_HOME=/home/rocket-chip
export COURSIER_CACHE="${COURSIER_CACHE:-/tools/coursier}"
export SBT_BOOT_DIR="${SBT_BOOT_DIR:-/tools/sbt/boot}"
export SBT_GLOBAL_BASE="${SBT_GLOBAL_BASE:-/tools/sbt/global}"
export SBT_IVY_HOME="${SBT_IVY_HOME:-/tools/sbt/ivy}"
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export VERILATOR_ROOT=/tools/verilator

cd /home/rocket-chip

# Only the Scala build dependencies are required for this benchmark.
git reset --hard
git submodule deinit -f --all || true
rm -rf chisel3 firrtl hardfloat riscv-tools torture
git clean -fdx
git checkout 1bd8a2e239021a0d30573f26e68818b3b69f75e7
git submodule sync --recursive || true
git submodule update --init chisel3 firrtl hardfloat

export JAVA_HOME="${JAVA8_HOME:-/usr/lib/jvm/java-8-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/verilator/bin:/tools/riscv/bin:/opt/sbt-current/bin:$PATH"

mkdir -p "$COURSIER_CACHE" "$SBT_BOOT_DIR" "$SBT_GLOBAL_BASE" "$SBT_IVY_HOME"
ln -sfn /tools/verilator-v4.210 /tools/verilator
if [[ -d /tools/verilator/share/verilator/include ]]; then
  ln -sfn /tools/verilator/share/verilator/include /tools/verilator/include
fi

cat > /etc/rocket_chip_tools_path.sh <<EOF
export NUM_JOBS="${NUM_JOBS}"
export MAKEFLAGS="-j${NUM_JOBS}"
export ROCKETCHIP_HOME=/home/rocket-chip
export JAVA8_HOME=${JAVA8_HOME}
export JAVA11_HOME=${JAVA11_HOME}
export JAVA17_HOME=${JAVA17_HOME}
export JAVA_HOME=${JAVA_HOME}
export PATH=${JAVA_HOME}/bin:/tools/bin:/tools/verilator/bin:/tools/riscv/bin:/opt/sbt-current/bin:\$PATH
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export VERILATOR_ROOT=/tools/verilator
export VERILATOR_BIN=verilator_bin
export COURSIER_CACHE=${COURSIER_CACHE}
export SBT_BOOT_DIR=${SBT_BOOT_DIR}
export SBT_GLOBAL_BASE=${SBT_GLOBAL_BASE}
export SBT_IVY_HOME=${SBT_IVY_HOME}
EOF

# chisel3 in this historical tree expects firrtl to be available from the local Ivy repo.
cd /home/rocket-chip/firrtl
timeout 1200 "$JAVA_HOME/bin/java" \
  -Dsbt.log.noformat=true \
  -Dsbt.boot.directory="$SBT_BOOT_DIR" \
  -Dsbt.ivy.home="$SBT_IVY_HOME" \
  -jar /home/rocket-chip/sbt-launch.jar \
  publishLocal \
  >/tmp/rocketchip-firrtl-publish.log 2>&1
tail -n 20 /tmp/rocketchip-firrtl-publish.log || true

# Warm the root build so the benchmark run pays only for the reproducer itself.
cd /home/rocket-chip
timeout 1200 "$JAVA_HOME/bin/java" \
  -Dsbt.log.noformat=true \
  -Dsbt.boot.directory="$SBT_BOOT_DIR" \
  -Dsbt.ivy.home="$SBT_IVY_HOME" \
  -jar ./sbt-launch.jar \
  about \
  >/tmp/rocketchip-sbt-about.log 2>&1 || true
tail -n 20 /tmp/rocketchip-sbt-about.log || true

echo "[INFO] Prepared $(git rev-parse HEAD)"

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
