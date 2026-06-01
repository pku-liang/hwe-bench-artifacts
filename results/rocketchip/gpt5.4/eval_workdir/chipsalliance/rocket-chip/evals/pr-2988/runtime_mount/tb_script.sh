#!/bin/bash
set -uo pipefail

cd /home/rocket-chip || exit 1

if [ -d /usr/lib/jvm/java-11-openjdk-amd64 ]; then
  export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
fi
if [ -n "${JAVA_HOME:-}" ]; then
  export PATH="$JAVA_HOME/bin:$PATH"
fi

export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv

TMP_DIR=/home/rocket-chip/.hwe-bench/hypervisor-rve64
CONFIG_FILE=src/main/scala/system/HweBenchHypervisorRVEConfigs.scala
TEST_NAME=hypervisor_rve_guard

mkdir -p "$TMP_DIR"
rm -rf "$TMP_DIR"/*
mkdir -p "$TMP_DIR/out"

cat > "$CONFIG_FILE" <<'EOF'
package freechips.rocketchip.system

import freechips.rocketchip.config.Config
import freechips.rocketchip.subsystem._

class WithHweBenchRVE extends Config((site, here, up) => {
  case RocketTilesKey => up(RocketTilesKey, site).map { r =>
    r.copy(core = r.core.copy(useRVE = true))
  }
})

class HweBenchRVEOnlyConfig extends Config(
  new WithHweBenchRVE ++
  new WithoutFPU ++
  new DefaultConfig
)

class HweBenchHypervisorOnlyConfig extends Config(
  new WithHypervisor ++
  new WithoutFPU ++
  new DefaultConfig
)

class HweBenchHypervisorRVEInvalidConfig extends Config(
  new WithHweBenchRVE ++
  new WithHypervisor ++
  new WithoutFPU ++
  new DefaultConfig
)
EOF

run_generator() {
  local config_name="$1"
  local log_file="$2"
  local out_dir="$TMP_DIR/out/$config_name"

  mkdir -p "$out_dir"
  timeout 1200 sbt -Dsbt.log.noformat=true \
    "runMain freechips.rocketchip.system.Generator -T freechips.rocketchip.system.TestHarness -C freechips.rocketchip.system.$config_name --target-dir $out_dir" \
    2>&1 | tee "$log_file"
  return "${PIPESTATUS[0]}"
}

run_generator HweBenchRVEOnlyConfig "$TMP_DIR/rve_only.log"
rve_only_status=$?

run_generator HweBenchHypervisorOnlyConfig "$TMP_DIR/hypervisor_only.log"
hypervisor_only_status=$?

run_generator HweBenchHypervisorRVEInvalidConfig "$TMP_DIR/invalid.log"
invalid_status=$?

echo "HWE_BENCH_RESULTS_START"
if [ "$rve_only_status" -eq 0 ] &&
   [ "$hypervisor_only_status" -eq 0 ] &&
   [ "$invalid_status" -ne 0 ] &&
   [ "$invalid_status" -ne 124 ]; then
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: $TEST_NAME ... FAIL"
echo "HWE_BENCH_RESULTS_END"

if [ "$rve_only_status" -ne 0 ]; then
  echo "RVE-only control configuration failed with status $rve_only_status."
  tail -n 40 "$TMP_DIR/rve_only.log"
fi

if [ "$hypervisor_only_status" -ne 0 ]; then
  echo "Hypervisor-only control configuration failed with status $hypervisor_only_status."
  tail -n 40 "$TMP_DIR/hypervisor_only.log"
fi

if [ "$invalid_status" -eq 0 ]; then
  echo "Generator unexpectedly accepted the invalid RVE + Hypervisor configuration."
elif [ "$invalid_status" -eq 124 ]; then
  echo "Invalid RVE + Hypervisor configuration timed out."
  tail -n 40 "$TMP_DIR/invalid.log"
fi

exit 1
