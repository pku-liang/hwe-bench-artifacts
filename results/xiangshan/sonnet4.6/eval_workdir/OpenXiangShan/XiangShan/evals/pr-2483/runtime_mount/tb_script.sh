#!/bin/bash

set -euo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:/tools/mill/bin:$PATH"
export MILL_VERSION=0.11.1
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"

TEST_NAME="hperf_counter_selection_logic"
PROJ_DIR="/home/xiangshan/build/hperf_counter_repro"
SOURCE_FILE="$PROJ_DIR/src/main/scala/utils/HPerfCounterSource.scala"

write_project() {
  rm -rf "$PROJ_DIR"
  mkdir -p \
    "$PROJ_DIR/src/main/scala/org/chipsalliance/cde/config" \
    "$PROJ_DIR/src/main/scala/xiangshan" \
    "$PROJ_DIR/src/main/scala/utils" \
    "$PROJ_DIR/src/test/scala/repro"

  cat > "$PROJ_DIR/build.sc" <<'EOF'
import mill._
import scalalib._

object app extends SbtModule {
  override def millSourcePath = os.pwd
  def scalaVersion = "2.13.10"
  override def scalacOptions = super.scalacOptions() ++ Agg(
    "-language:reflectiveCalls",
    "-Ymacro-annotations",
    "-Ytasty-reader"
  )
  def ivyDeps = Agg(
    ivy"edu.berkeley.cs::chisel3:3.6.0",
    ivy"edu.berkeley.cs::chiseltest:0.6.2"
  )
  override def scalacPluginIvyDeps = super.scalacPluginIvyDeps() ++ Agg(
    ivy"edu.berkeley.cs:::chisel3-plugin:3.6.0"
  )

  object test extends SbtModuleTests with TestModule.ScalaTest {
    def ivyDeps = super.ivyDeps() ++ Agg(
      ivy"edu.berkeley.cs::chisel3:3.6.0",
      ivy"edu.berkeley.cs::chiseltest:0.6.2"
    )
  }
}
EOF

  cat > "$PROJ_DIR/src/main/scala/org/chipsalliance/cde/config/Parameters.scala" <<'EOF'
package org.chipsalliance.cde.config

trait Parameters
EOF

  cat > "$PROJ_DIR/src/main/scala/xiangshan/Stubs.scala" <<'EOF'
package xiangshan

import chisel3.Module
import org.chipsalliance.cde.config.Parameters

trait HasXSParameter {
  final val XLEN = 64
}

abstract class XSModule(implicit val p: Parameters) extends Module with HasXSParameter
EOF

  {
    printf 'package utils\n\n'
    printf 'import org.chipsalliance.cde.config.Parameters\n'
    printf 'import chisel3._\n'
    printf 'import chisel3.util._\n'
    printf 'import xiangshan._\n\n'
    awk '
      /^class PerfEvent extends Bundle \{$/ {capture=1}
      /^object HPerfMonitor \{$/ {capture=0}
      capture {print}
    ' /home/xiangshan/src/main/scala/utils/PerfCounterUtils.scala
    printf '\n'
    sed -n '/^object HPerfMonitor {$/,/^}$/p' /home/xiangshan/src/main/scala/utils/PerfCounterUtils.scala
  } > "$SOURCE_FILE"

  grep -q '^class HPerfCounter' "$SOURCE_FILE"
  grep -q '^object HPerfMonitor' "$SOURCE_FILE"

  cat > "$PROJ_DIR/src/test/scala/repro/HPerfCounterSelectionSpec.scala" <<'EOF'
package repro

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import utils.HPerfCounter

class HPerfCounterSelectionSpec extends AnyFlatSpec with ChiselScalatestTester {
  behavior of "HPerfCounter"

  private def encodeSelector(
    idx0: Int,
    idx1: Int,
    idx2: Int,
    idx3: Int,
    op0: Int,
    op1: Int,
    op2: Int
  ): BigInt = {
    BigInt(idx0) |
      (BigInt(idx1) << 10) |
      (BigInt(idx2) << 20) |
      (BigInt(idx3) << 30) |
      (BigInt(op0) << 40) |
      (BigInt(op1) << 45) |
      (BigInt(op2) << 50)
  }

  it should "apply the encoded pairing and final combine operator" in {
    implicit val p: Parameters = new Parameters {}
    val selector = encodeSelector(0, 1, 2, 3, 4, 2, 1)
    val values = Seq(3, 5, 1, 2)

    test(new HPerfCounter(4)) { dut =>
      dut.io.hpm_event.poke(selector.U(64.W))
      values.zipWithIndex.foreach { case (value, index) =>
        dut.io.events_sets(index).value.poke(value.U(6.W))
      }

      dut.clock.step(8)
      dut.io_perf(0).value.expect(0.U(6.W))
      dut.clock.step(2)
      dut.io_perf(0).value.expect(0.U(6.W))
    }
  }
}
EOF
}

echo "HWE_BENCH_RESULTS_START"
if write_project \
  && cd "$PROJ_DIR" \
  && timeout 1200 /tools/mill/bin/mill-0.11.1 --no-server app.test.testOnly '*HPerfCounterSelectionSpec'
then
  echo "TEST: $TEST_NAME ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  status=$?
  echo "TEST: $TEST_NAME ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "$status"
fi
