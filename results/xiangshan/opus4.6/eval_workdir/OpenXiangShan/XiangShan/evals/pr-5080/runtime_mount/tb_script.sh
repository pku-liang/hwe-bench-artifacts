#!/bin/bash
set -euo pipefail

cd /home/xiangshan

if [[ -z "${JAVA_HOME:-}" || ! -x "${JAVA_HOME}/bin/java" ]]; then
  if [[ -x /usr/lib/jvm/java-11-openjdk-amd64/bin/java ]]; then
    export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
  else
    export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
  fi
fi

find_verilator_include() {
  local candidates=(
    "${VERILATOR_ROOT:-}/include"
    "${VERILATOR_ROOT:-}/share/verilator/include"
    "/tools/verilator/include"
    "/tools/verilator/share/verilator/include"
    "/tools/v4.210/share/verilator/include"
    "/tools/verilator-v4.210/share/verilator/include"
    "/tools/verilator-v5.008/share/verilator/include"
  )
  local path
  for path in "${candidates[@]}"; do
    if [[ -d "$path" ]]; then
      echo "$path"
      return 0
    fi
  done
  find /tools -path '*/share/verilator/include' -type d 2>/dev/null | head -n1
}

find_verilator_includer() {
  local candidates=(
    "${VERILATOR_ROOT:-}/bin/verilator_includer"
    "${VERILATOR_ROOT:-}/share/verilator/bin/verilator_includer"
    "/tools/verilator/bin/verilator_includer"
    "/tools/verilator/share/verilator/bin/verilator_includer"
    "/tools/v4.210/share/verilator/bin/verilator_includer"
    "/tools/verilator-v4.210/share/verilator/bin/verilator_includer"
    "/tools/verilator-v5.008/share/verilator/bin/verilator_includer"
  )
  local path
  for path in "${candidates[@]}"; do
    if [[ -x "$path" ]]; then
      echo "$path"
      return 0
    fi
  done
  find /tools -path '*/share/verilator/bin/verilator_includer' -type f 2>/dev/null | head -n1
}

VERILATOR_INCLUDE_DIR="$(find_verilator_include)"
VERILATOR_INCLUDER="$(find_verilator_includer)"
LOCAL_VERILATOR_ROOT=/home/xiangshan/.verilator-root
SYSTEM_VERILATOR_BIN="$(dirname "$(command -v verilator)")"

if [[ -z "$VERILATOR_INCLUDE_DIR" || -z "$VERILATOR_INCLUDER" ]]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: counterfilter_overflow ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi

rm -rf "$LOCAL_VERILATOR_ROOT" build/CounterFilterOverflowTest
mkdir -p \
  "$LOCAL_VERILATOR_ROOT/bin" \
  "$LOCAL_VERILATOR_ROOT/share/verilator/bin" \
  "$LOCAL_VERILATOR_ROOT/share/verilator" \
  src/test/scala/xiangshan/mem/prefetch

ln -sfn "$VERILATOR_INCLUDE_DIR" "$LOCAL_VERILATOR_ROOT/share/verilator/include"
ln -sfn "$LOCAL_VERILATOR_ROOT/share/verilator/include" "$LOCAL_VERILATOR_ROOT/include"
for tool in "$SYSTEM_VERILATOR_BIN"/*; do
  [[ -x "$tool" ]] || continue
  cp -Lfp "$tool" "$LOCAL_VERILATOR_ROOT/bin/$(basename "$tool")"
done
cp -Lfp "$VERILATOR_INCLUDER" "$LOCAL_VERILATOR_ROOT/bin/verilator_includer"
cp -Lfp "$VERILATOR_INCLUDER" "$LOCAL_VERILATOR_ROOT/share/verilator/bin/verilator_includer"

export VERILATOR_ROOT="$LOCAL_VERILATOR_ROOT"
export VERILATOR="$VERILATOR_ROOT/bin/verilator"
export PATH="$JAVA_HOME/bin:$VERILATOR_ROOT/bin:/tools/verilator/bin:/tools/mill/bin:/tools/riscv/bin:$PATH"

cat > src/test/scala/xiangshan/mem/prefetch/CounterFilterOverflowTest.scala <<'EOF'
package xiangshan.mem.prefetch

import chisel3._
import chiseltest._
import firrtl2.options.TargetDirAnnotation
import org.scalatest.flatspec.AnyFlatSpec
import top.DefaultConfig
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.{XSCoreParamsKey, XSTileKey}

class CounterFilterOverflowTest extends AnyFlatSpec with ChiselScalatestTester {
  behavior of "CounterFilter"

  it should "accept sustained allocations without firing internal overflow asserts" in {
    val defaultConfig = new DefaultConfig
    implicit val config: org.chipsalliance.cde.config.Parameters = defaultConfig
      .alterPartial {
        case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy()
        case LogUtilsOptionsKey => LogUtilsOptions(
          enableDebug = false,
          enablePerf = false,
          fpgaPlatform = false,
          enableXMR = true
        )
        case PerfCounterOptionsKey => PerfCounterOptions(
          enablePerfPrint = false,
          enablePerfDB = false,
          perfLevel = XSPerfLevel.NORMAL,
          perfDBHartID = 0
        )
      }

    test(new CounterFilter()(config)).withAnnotations(Seq(
      VerilatorBackendAnnotation,
      TargetDirAnnotation("build/CounterFilterOverflowTest")
    )) { dut =>
      for (i <- dut.io.query.indices) {
        dut.io.query(i).req.valid.poke(false.B)
        dut.io.query(i).req.bits.idx.poke(0.U)
        dut.io.query(i).req.bits.way.poke(0.U)
      }

      for (cycle <- 0 until 12) {
        for (i <- dut.io.ld_in.indices) {
          dut.io.ld_in(i).valid.poke(true.B)
          dut.io.ld_in(i).bits.idx.poke((cycle + i).U)
          dut.io.ld_in(i).bits.way.poke((i % 2).U)
        }
        dut.clock.step()
      }
    }
  }
}
EOF

set +e
mill -i xiangshan.test.testOnly xiangshan.mem.prefetch.CounterFilterOverflowTest
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: counterfilter_overflow ... PASS"
else
  echo "TEST: counterfilter_overflow ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit $rc
