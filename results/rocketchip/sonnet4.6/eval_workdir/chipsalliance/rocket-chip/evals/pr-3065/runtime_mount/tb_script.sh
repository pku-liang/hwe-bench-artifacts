#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export RISCV_HOME="${RISCV_HOME:-${RISCV:-/tools/riscv}}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:$PATH"

test_name="sv57_hypervisor_elaboration"
bench_root="/home/rocket-chip/.hwe-bench/pr-3065"
config_file="src/main/scala/system/HweBenchSv57HypervisorConfig.scala"
target_dir="$bench_root/firrtl"
run_log="$bench_root/${test_name}.log"

mkdir -p "$bench_root"

cat > "$config_file" <<'EOF'
package freechips.rocketchip.system

import freechips.rocketchip.config.Config
import freechips.rocketchip.rocket.PgLevels
import freechips.rocketchip.subsystem.WithHypervisor

class WithSv57 extends Config((site, here, up) => {
  case PgLevels => 5
})

class HweBenchSv57HypervisorConfig extends Config(
  new WithSv57 ++
  new WithHypervisor ++
  new DefaultConfig
)
EOF

rm -rf "$target_dir"
mkdir -p "$target_dir"

status=0
set +e
timeout 1200 sbt -Dsbt.log.noformat=true -Dsbt.supershell=false \
  "runMain freechips.rocketchip.system.Generator -T freechips.rocketchip.system.TestHarness -C freechips.rocketchip.system.HweBenchSv57HypervisorConfig -td $target_dir" \
  >"$run_log" 2>&1
status=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: $test_name ... PASS"
else
  echo "TEST: $test_name ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ "$status" -ne 0 ]; then
  tail -n 120 "$run_log"
fi

exit "$status"
