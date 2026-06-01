#!/bin/bash
set -uo pipefail

cd /home/rocket-chip

export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv

TEST_NAME="hypervisor_csr_decode"
TEST_FILE="src/test/scala/hwebench/pr2994/HWEBenchPR2994HypervisorCSRDecodeSpec.scala"
RUN_LOG="/home/rocket-chip/${TEST_NAME}.log"
TARGET_DIR="/home/rocket-chip/testbuild-hypervisor-csr"

mkdir -p "$(dirname "$TEST_FILE")"
rm -rf "$TARGET_DIR"

cat > "$TEST_FILE" <<'EOF'
package hwebench.pr2994

import java.io.File

import freechips.rocketchip.config.Config
import firrtl.options.TargetDirAnnotation
import freechips.rocketchip.stage.{ConfigsAnnotation, TopModuleAnnotation}
import freechips.rocketchip.system.RocketChipStage
import org.scalatest.flatspec.AnyFlatSpec

class HWEBenchPR2994HypervisorDefaultConfig extends Config(
  new freechips.rocketchip.subsystem.WithHypervisor ++
  new freechips.rocketchip.system.DefaultConfig
)

class HWEBenchPR2994HypervisorCSRDecodeSpec extends AnyFlatSpec {
  "Hypervisor-enabled default config elaboration" should "succeed" in {
    val dirName = System.getProperty("user.dir") + "/testbuild-hypervisor-csr"
    val dir = new File(dirName)
    if (!dir.exists()) dir.mkdirs()

    new RocketChipStage().run(Seq(
      new TargetDirAnnotation(dirName),
      new TopModuleAnnotation(Class.forName("freechips.rocketchip.system.TestHarness")),
      new ConfigsAnnotation(Seq("hwebench.pr2994.HWEBenchPR2994HypervisorDefaultConfig"))
    ))
  }
}
EOF

status=0
timeout 1200 sbt -Dsbt.supershell=false "testOnly hwebench.pr2994.HWEBenchPR2994HypervisorCSRDecodeSpec" \
  2>&1 | tee "$RUN_LOG" || status=${PIPESTATUS[0]}

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
