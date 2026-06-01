#!/bin/bash
set -u -o pipefail

test_name="aes64ks1i_decode"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${test_name} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

fail_and_exit() {
  local message="$1"
  echo "$message" >&2
  emit_result "FAIL"
  exit 1
}

cd /home/rocket-chip || fail_and_exit "failed to enter /home/rocket-chip"

export LANG=C.UTF-8
export LC_ALL=C.UTF-8
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="${JAVA_HOME}/bin:${PATH}"
export RISCV_HOME="${RISCV_HOME:-${RISCV:-/tools/riscv}}"
export MILL_VERSION=0.10.11

if [ ! -x ./mill ]; then
  curl -fsSL -o ./mill https://github.com/com-lihaoyi/mill/releases/download/0.10.11/0.10.11 || \
    fail_and_exit "failed to download mill launcher"
  chmod +x ./mill || fail_and_exit "failed to make mill executable"
fi

mkdir -p src/test/scala/rocket || fail_and_exit "failed to create test directory"
cat > src/test/scala/rocket/AES64KS1IDecodeSpec.scala <<'EOF' || fail_and_exit "failed to write Scala test"
package freechips.rocketchip.rocket

import chisel3.util.BitPat
import freechips.rocketchip.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers

class AES64KS1IDecodeSpec extends AnyFlatSpec with Matchers {
  implicit val p: Parameters = Parameters.empty

  private val rxs2Index = 6
  private val selAlu2Index = 12
  private val selImmIndex = 14

  "AES64KS1I decode" should "use the rnum field as an immediate and not as rs2" in {
    val ks1Entry = new ZKND64Decode().table.collectFirst {
      case (pattern, signals) if pattern == Instructions.AES64KS1I => signals
    }.getOrElse(fail("missing AES64KS1I decode entry"))

    ks1Entry(rxs2Index) shouldBe N
    ks1Entry(selAlu2Index) shouldBe BitPat(A2_IMM)
    ks1Entry(selImmIndex) shouldBe BitPat(IMM_I)
  }
}
EOF

# Mill caches task outputs in out/, and the build's Chisel version is derived
# from environment variables that are not tracked in those task hashes.
rm -rf out || fail_and_exit "failed to clear mill output cache"

test_rc=0
if env chisel3Version=3.6.0 "chisel3-pluginVersion=3.6.0" \
  ./mill --no-server rocketchip.test.testOnly freechips.rocketchip.rocket.AES64KS1IDecodeSpec; then
  emit_result "PASS"
else
  test_rc=$?
  emit_result "FAIL"
fi

exit "${test_rc}"
