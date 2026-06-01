#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

ROOT=/home/rocket-chip
WORK=$ROOT/work
LOGDIR=$ROOT/logs

export HOME=$ROOT/home
export SBT_IVY_HOME=$ROOT/.ivy2
export SBT_BOOT_DIR=$ROOT/.sbt/boot
export SBT_GLOBAL_BASE=$ROOT/.sbt/global

mkdir -p "$HOME" "$SBT_IVY_HOME" "$SBT_BOOT_DIR" "$SBT_GLOBAL_BASE" "$LOGDIR"
rm -rf "$WORK"
mkdir -p "$WORK"

find "$ROOT" -mindepth 1 -maxdepth 1 \
  ! -name .git \
  ! -name .ivy2 \
  ! -name .prepare-cache \
  ! -name .sbt \
  ! -name bench_assets \
  ! -name bench_tools \
  ! -name home \
  ! -name logs \
  ! -name lrsc-harness \
  ! -name work \
  -exec cp -a {} "$WORK"/ \;

SBT_CMD=(
  /opt/jdk8/bin/java
  -Dsbt.override.build.repos=true
  -Dsbt.repository.config=/home/rocket-chip/.sbt/repositories
  -Xmx2G
  -Xss8M
  -XX:MaxPermSize=256M
  -jar
  /home/rocket-chip/sbt-launch.jar
)

echo "HWE_BENCH_RESULTS_START"

set +e
(
  cd "$WORK"
  timeout 1200 "${SBT_CMD[@]}" "project rocketchip" "run-main rocketchip.LRSCBugRepro"
) >"$LOGDIR/lrsc_repro.log" 2>&1
ec=$?
set -e

if [[ $ec -eq 0 ]]; then
  echo "TEST: lrsc_mshr_secondary_dirty ... PASS"
else
  echo "TEST: lrsc_mshr_secondary_dirty ... FAIL"
fi

echo "HWE_BENCH_RESULTS_END"
exit "$ec"
