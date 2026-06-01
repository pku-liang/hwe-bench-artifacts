#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

git checkout 40416beda7586455f74cf90fdf457ee0640315f6
git submodule update --init chisel3 firrtl hardfloat

cat > /home/rocket-chip/.sbt-repositories <<'EOF'
[repositories]
  local
  maven-central
  sonatype-releases: https://oss.sonatype.org/content/repositories/releases
  sonatype-snapshots: https://oss.sonatype.org/content/repositories/snapshots
  sbt-plugin-releases: https://repo.scala-sbt.org/scalasbt/sbt-plugin-releases/, [organization]/[module]/scala_[scalaVersion]/sbt_[sbtVersion]/[revision]/[type]s/[artifact](-[classifier]).[ext]
  typesafe-ivy-releases: https://repo.typesafe.com/typesafe/ivy-releases/, [organization]/[module]/(scala_[scalaVersion]/)(sbt_[sbtVersion]/)[revision]/[type]s/[artifact](-[classifier]).[ext]
EOF

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv

SBT_CMD='java -Dsbt.override.build.repos=true -Dsbt.repository.config=/home/rocket-chip/.sbt-repositories -Dsbt.log.noformat=true -Xmx3G -Xss8M -jar /home/rocket-chip/sbt-launch.jar'

timeout 1200 make -C firrtl SBT="$SBT_CMD" root_dir=/home/rocket-chip/firrtl build-scala

mkdir -p /home/rocket-chip/lib /home/rocket-chip/chisel3/lib
cp -p /home/rocket-chip/firrtl/utils/bin/firrtl.jar /home/rocket-chip/lib/firrtl.jar
cp -p /home/rocket-chip/firrtl/utils/bin/firrtl.jar /home/rocket-chip/chisel3/lib/firrtl.jar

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
