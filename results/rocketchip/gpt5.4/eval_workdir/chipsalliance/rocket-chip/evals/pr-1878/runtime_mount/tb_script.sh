#!/bin/bash
set -uo pipefail

cd /home/rocket-chip

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv

cat > /home/rocket-chip/.sbt-repositories <<'EOF'
[repositories]
  local
  maven-central
  sonatype-releases: https://oss.sonatype.org/content/repositories/releases
  sonatype-snapshots: https://oss.sonatype.org/content/repositories/snapshots
  sbt-plugin-releases: https://repo.scala-sbt.org/scalasbt/sbt-plugin-releases/, [organization]/[module]/scala_[scalaVersion]/sbt_[sbtVersion]/[revision]/[type]s/[artifact](-[classifier]).[ext]
  typesafe-ivy-releases: https://repo.typesafe.com/typesafe/ivy-releases/, [organization]/[module]/(scala_[scalaVersion]/)(sbt_[sbtVersion]/)[revision]/[type]s/[artifact](-[classifier]).[ext]
EOF

SBT_CMD=(java -Dsbt.override.build.repos=true -Dsbt.repository.config=/home/rocket-chip/.sbt-repositories -Dsbt.log.noformat=true -Xmx3G -Xss8M -jar /home/rocket-chip/sbt-launch.jar)
SBT_MAKE='java -Dsbt.override.build.repos=true -Dsbt.repository.config=/home/rocket-chip/.sbt-repositories -Dsbt.log.noformat=true -Xmx3G -Xss8M -jar /home/rocket-chip/sbt-launch.jar'
GEN_DIR=/home/rocket-chip/.pr1878-gen
FIR_FILE="$GEN_DIR/freechips.rocketchip.system.DefaultConfig.fir"
FIRRTL_JAR=/home/rocket-chip/firrtl/utils/bin/firrtl.jar

echo "HWE_BENCH_RESULTS_START"

if [[ ! -f "$FIRRTL_JAR" ]]; then
  timeout 1200 make -C firrtl SBT="$SBT_MAKE" root_dir=/home/rocket-chip/firrtl build-scala
  status=$?
  if [[ "$status" -ne 0 ]]; then
    echo "TEST: misa_x_bit ... FAIL"
    echo "HWE_BENCH_RESULTS_END"
    echo "Failed to rebuild firrtl.jar" >&2
    exit "$status"
  fi
fi

mkdir -p /home/rocket-chip/lib /home/rocket-chip/chisel3/lib
cp -p "$FIRRTL_JAR" /home/rocket-chip/lib/firrtl.jar
cp -p "$FIRRTL_JAR" /home/rocket-chip/chisel3/lib/firrtl.jar
status=$?
if [[ "$status" -ne 0 ]]; then
  echo "TEST: misa_x_bit ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  echo "Failed to stage firrtl.jar" >&2
  exit "$status"
fi

rm -rf "$GEN_DIR"
mkdir -p "$GEN_DIR"

timeout 1200 "${SBT_CMD[@]}" "runMain freechips.rocketchip.system.Generator $GEN_DIR freechips.rocketchip.system TestHarness freechips.rocketchip.system DefaultConfig"
status=$?
if [[ "$status" -ne 0 ]]; then
  echo "TEST: misa_x_bit ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "$status"
fi

if ! misa_info=$(python3 - <<'PY'
import re
import sys
from pathlib import Path

fir_path = Path("/home/rocket-chip/.pr1878-gen/freechips.rocketchip.system.DefaultConfig.fir")
text = fir_path.read_text()
match = re.search(r'reg reg_misa : UInt, clock with : \(reset => \(reset, UInt<64>\("h([0-9a-fA-F]+)"\)\)\)', text)
if not match:
    sys.exit(2)
misa = int(match.group(1), 16)
print(match.group(1))
print("1" if misa & (1 << 23) else "0")
PY
); then
  echo "TEST: misa_x_bit ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  echo "Failed to parse reg_misa reset from $FIR_FILE" >&2
  exit 1
fi

misa_hex=$(printf '%s\n' "$misa_info" | sed -n '1p')
x_bit=$(printf '%s\n' "$misa_info" | sed -n '2p')
echo "Observed misa reset: $misa_hex"

if [[ "$x_bit" == "1" ]]; then
  echo "TEST: misa_x_bit ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: misa_x_bit ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
