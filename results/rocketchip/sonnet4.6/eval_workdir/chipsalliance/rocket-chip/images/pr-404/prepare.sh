#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/verilator/bin:/tools/riscv/bin:/opt/sbt-current/bin:$PATH"
export SBT_BOOT_DIR="${SBT_BOOT_DIR:-/tools/sbt/boot}"
export SBT_IVY_HOME="${SBT_IVY_HOME:-/tools/sbt/ivy}"

SBT_REPO_DIR="/home/rocket-chip/.sbt"
SBT_REPO_FILE="$SBT_REPO_DIR/repositories"

write_sbt_repositories() {
  mkdir -p "$SBT_REPO_DIR"
  cat > "$SBT_REPO_FILE" <<'EOF'
[repositories]
  local
  maven-central: https://repo1.maven.org/maven2/
  sbt-plugin-releases: https://repo.scala-sbt.org/scalasbt/sbt-plugin-releases/, [organization]/[module]/scala_[scalaVersion]/sbt_[sbtVersion]/[revision]/[type]s/[artifact](-[classifier]).[ext]
  typesafe-ivy-releases: https://repo.typesafe.com/typesafe/ivy-releases/, [organization]/[module]/[revision]/[type]s/[artifact](-[classifier]).[ext]
  typesafe-releases: https://repo.typesafe.com/typesafe/releases/
  sonatype-snapshots: https://oss.sonatype.org/content/repositories/snapshots
  typesafe-ivy-snapshots: https://repo.typesafe.com/typesafe/ivy-snapshots/, [organization]/[module]/[revision]/[type]s/[artifact](-[classifier]).[ext]
  jgit-repo: https://download.eclipse.org/jgit/maven/
EOF
}

run_sbt() {
  java \
    -Dsbt.log.noformat=true \
    -Dsbt.override.build.repos=true \
    -Dsbt.repository.config="$SBT_REPO_FILE" \
    -Dsbt.boot.directory="$SBT_BOOT_DIR" \
    -Dsbt.ivy.home="$SBT_IVY_HOME" \
    -Xmx4G \
    -Xss8M \
    -jar /home/rocket-chip/sbt-launch.jar \
    "$@"
}

run_sbt_retry() {
  local attempt
  for attempt in 1 2 3; do
    if run_sbt "$@"; then
      return 0
    fi
    echo "[WARN] sbt attempt $attempt failed for: $*" >&2
    sleep 2
  done
  return 1
}

git reset --hard
git clean -fdx
git checkout f0690529698617fc66b951128f602223deb975b4
git submodule sync --recursive || true

# The reproducer only needs the Scala/FIRRTL dependencies. Avoid cloning
# historical riscv-tools and torture trees during image build.
git submodule update --init chisel3 context-dependent-environments firrtl hardfloat

write_sbt_repositories
mkdir -p "$SBT_BOOT_DIR" "$SBT_IVY_HOME"

# Bake the SBT and FIRRTL artifacts into the baseline so test-run and
# fix-run do not depend on fresh network downloads.
run_sbt_retry "show scalaVersion" >/tmp/rocketchip-root-sbt.log 2>&1
tail -n 20 /tmp/rocketchip-root-sbt.log || true

(
  cd firrtl
  run_sbt_retry assembly
) >/tmp/rocketchip-firrtl-assembly.log 2>&1
tail -n 20 /tmp/rocketchip-firrtl-assembly.log || true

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
