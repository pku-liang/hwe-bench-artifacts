#!/bin/bash
set -uo pipefail

cd /home/rocket-chip || exit 1

if [[ -f /etc/rocket_chip_tools_path.sh ]]; then
  # The harness persists the selected Java/SBT/Verilator toolchain here.
  source /etc/rocket_chip_tools_path.sh
fi

if [[ -d /usr/lib/jvm/java-11-openjdk-amd64 ]]; then
  export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
  export PATH="$JAVA_HOME/bin:$PATH"
fi

export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export RISCV="${RISCV:-/tools/riscv}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export PATH="$VERILATOR_ROOT/bin:$PATH"

WORK_DIR=/home/rocket-chip/.hwe-bench-vsstatus-xs
SCALA_DIR=/home/rocket-chip/src/main/scala/hwebench
SCALA_FILE="$SCALA_DIR/VsstatusXsHarness.scala"
CPP_FILE="$WORK_DIR/vsstatus_xs_tb.cpp"
GEN_DIR="$WORK_DIR/generated"
RUN_LOG="$WORK_DIR/run.log"
VERILATOR_WRAPPER="$WORK_DIR/verilator-root"
VERILATOR_BIN="$VERILATOR_WRAPPER/bin/verilator"

mkdir -p "$SCALA_DIR" "$WORK_DIR"
rm -rf "$GEN_DIR" "$WORK_DIR/obj_dir"
mkdir -p "$VERILATOR_WRAPPER/bin"
cp /tools/verilator/bin/verilator "$VERILATOR_BIN"
chmod +x "$VERILATOR_BIN"
ln -sfn /tools/verilator/bin/verilator_bin "$VERILATOR_WRAPPER/bin/verilator_bin"
ln -sfn /tools/verilator/share/verilator/bin/verilator_includer "$VERILATOR_WRAPPER/bin/verilator_includer"
ln -sfn /tools/verilator/include "$VERILATOR_WRAPPER/include"
export VERILATOR_ROOT="$VERILATOR_WRAPPER"

cat > "$SCALA_FILE" <<'EOF'
package hwebench

import chisel3._
import chisel3.stage.ChiselStage

import freechips.rocketchip.config.Parameters
import freechips.rocketchip.diplomacy.LazyModule
import freechips.rocketchip.rocket.{CSR, CSRs, CSRFile, EventSet, EventSets}
import freechips.rocketchip.subsystem.WithHypervisor
import freechips.rocketchip.system.{ExampleRocketSystem, RoccExampleConfig}

object VsstatusXsHarnessParams {
  private val config = new WithHypervisor ++ new RoccExampleConfig
  private val system = LazyModule(new ExampleRocketSystem()(config))
  implicit val params: Parameters = system.rocketTiles.head.p
}

class VsstatusXsHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val writeEnable = Input(Bool())
    val writeData = Input(UInt(p(freechips.rocketchip.tile.XLen).W))
    val xs = Output(UInt(2.W))
  })

  private val dummyEventSets = new EventSets(Seq(
    new EventSet(
      (_: UInt, _: UInt) => false.B,
      Seq("never" -> (() => false.B))
    )
  ))

  val csr = Module(new CSRFile(dummyEventSets))

  csr.io.ungated_clock := clock
  csr.io.interrupts := 0.U.asTypeOf(csr.io.interrupts)
  csr.io.hartid := 0.U
  csr.io.rw.addr := Mux(io.writeEnable, CSRs.vsstatus.U(CSR.ADDRSZ.W), 0.U(CSR.ADDRSZ.W))
  csr.io.rw.cmd := Mux(io.writeEnable, CSR.W, CSR.N)
  csr.io.rw.wdata := io.writeData
  csr.io.decode.foreach(_.inst := 0.U)
  csr.io.exception := false.B
  csr.io.retire := 0.U
  csr.io.cause := 0.U
  csr.io.pc := 0.U
  csr.io.tval := 0.U
  csr.io.htval := 0.U
  csr.io.gva := false.B
  csr.io.fcsr_flags.valid := false.B
  csr.io.fcsr_flags.bits := 0.U
  csr.io.set_fs_dirty.foreach(_ := false.B)
  csr.io.rocc_interrupt := false.B
  csr.io.counters.foreach(_.inc := 0.U)
  csr.io.inst.foreach(_ := 0.U)
  csr.io.vector.foreach { vector =>
    vector.set_vs_dirty := false.B
    vector.set_vconfig.valid := false.B
    vector.set_vconfig.bits := 0.U.asTypeOf(vector.set_vconfig.bits)
    vector.set_vstart.valid := false.B
    vector.set_vstart.bits := 0.U
    vector.set_vxsat := false.B
  }

  io.xs := csr.io.gstatus.xs
}

object EmitVsstatusXsHarness extends App {
  val targetDir = if (args.nonEmpty) args(0) else "generated"
  new ChiselStage().emitVerilog(
    new VsstatusXsHarness()(VsstatusXsHarnessParams.params),
    Array("--target-dir", targetDir)
  )
}
EOF

cat > "$CPP_FILE" <<'EOF'
#include "VVsstatusXsHarness.h"
#include "verilated.h"

static void tick(VVsstatusXsHarness& top) {
  top.clock = 0;
  top.eval();
  top.clock = 1;
  top.eval();
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  VVsstatusXsHarness top;

  top.reset = 1;
  top.io_writeEnable = 0;
  top.io_writeData = 0;
  tick(top);
  tick(top);

  top.reset = 0;
  tick(top);

  top.io_writeEnable = 1;
  top.io_writeData = 0;
  tick(top);

  top.io_writeEnable = 0;
  tick(top);

  top.final();
  return top.io_xs == 3 ? 0 : 1;
}
EOF

run_test() {
  timeout 1100 bash -lc '
    set -euo pipefail
    cd /home/rocket-chip
    sbt -Dsbt.log.noformat=true "runMain hwebench.EmitVsstatusXsHarness '"$GEN_DIR"'" 
    '"$VERILATOR_BIN"' --cc --exe \
      --top-module VsstatusXsHarness \
      -Mdir '"$WORK_DIR"'/obj_dir \
      '"$GEN_DIR"'/VsstatusXsHarness.v \
      '"$CPP_FILE"'
    sed -i "s|^VERILATOR_ROOT = .*|VERILATOR_ROOT = '"$VERILATOR_WRAPPER"'|" '"$WORK_DIR"'/obj_dir/VVsstatusXsHarness.mk
    make -C '"$WORK_DIR"'/obj_dir -f VVsstatusXsHarness.mk -j"${NUM_JOBS:-4}"
    '"$WORK_DIR"'/obj_dir/VVsstatusXsHarness
  ' >"$RUN_LOG" 2>&1
}

echo "HWE_BENCH_RESULTS_START"
if run_test; then
  echo "TEST: vsstatus_xs_rocc_read_only ... PASS"
  status=0
else
  tail -n 80 "$RUN_LOG" || true
  echo "TEST: vsstatus_xs_rocc_read_only ... FAIL"
  status=1
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
