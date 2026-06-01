#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

git checkout -f bdda2cb1451a8dc40de28b662d1413c549c6a393
git submodule deinit -f --all || true
rm -rf riscv-tools torture
git submodule update --init chisel3 firrtl hardfloat

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export VERILATOR_ROOT=/tools/verilator

cd /home/rocket-chip/firrtl
"$JAVA_HOME/bin/java" \
  -Dfile.encoding=UTF-8 \
  -Dsbt.log.noformat=true \
  -Xms1024m \
  -Xmx2048m \
  -Xss8M \
  -XX:MaxPermSize=256M \
  -jar /home/rocket-chip/sbt-launch.jar \
  "publishLocal"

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
