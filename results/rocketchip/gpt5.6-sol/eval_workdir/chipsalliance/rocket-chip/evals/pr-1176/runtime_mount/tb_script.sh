#!/bin/bash
set -uo pipefail

cd /home/rocket-chip || exit 1

if [[ -f /etc/rocket_chip_tools_path.sh ]]; then
  source /etc/rocket_chip_tools_path.sh
fi

export JAVA_HOME="${JAVA8_HOME:-/opt/jdk8}"
export PATH="${JAVA_HOME}/bin:${PATH}"
export RISCV="${RISCV:-/tools/riscv}"
export RISCV_HOME="${RISCV_HOME:-${RISCV}}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export PATH="${VERILATOR_ROOT}/bin:${PATH}"
export SBT_OPTS="${SBT_OPTS:--Xmx4G -Xss8M}"

WORK_DIR=/home/rocket-chip/.hwe-tlmmio
ADDON_DIR="${WORK_DIR}/addon"
SRC_DIR="${ADDON_DIR}/src/main/scala/hwebench"
REPO_FILE="${WORK_DIR}/repositories"
FIRRTL_LOG="${WORK_DIR}/firrtl-publish.log"
RUN_DIR="${WORK_DIR}/tb-run"
RUN_LOG="${WORK_DIR}/tb-run.log"
FIR_FILE="${RUN_DIR}/TLMMIOTieoffHarness.fir"
MODULE_FIR="${RUN_DIR}/TLMMIOExampleSystem.fir"
LOCAL_FIRRTL_JAR=/root/.ivy2/local/edu.berkeley.cs/firrtl_2.11/1.1-SNAPSHOT/jars/firrtl_2.11.jar

mkdir -p "${SRC_DIR}"

cat >"${REPO_FILE}" <<'EOF'
[repositories]
  local
  maven-central
  sbt-plugin-releases: https://repo.scala-sbt.org/scalasbt/sbt-plugin-releases/, [organization]/[module]/(scala_[scalaVersion]/)(sbt_[sbtVersion]/)[revision]/[type]s/[artifact](-[classifier]).[ext]
  sonatype-snapshots: https://oss.sonatype.org/content/repositories/snapshots
  sonatype-releases: https://oss.sonatype.org/content/repositories/releases
  typesafe-ivy-releases: https://repo.typesafe.com/typesafe/ivy-releases/, [organization]/[module]/(scala_[scalaVersion]/)(sbt_[sbtVersion]/)[revision]/[type]s/[artifact](-[classifier]).[ext]
EOF

cat >"${SRC_DIR}/TLMMIOProbe.scala" <<'EOF'
package hwebench

import Chisel._
import java.io.File
import freechips.rocketchip.config.Parameters
import freechips.rocketchip.coreplex._
import freechips.rocketchip.devices.tilelink._
import freechips.rocketchip.diplomacy.LazyModule
import freechips.rocketchip.system.TinyConfig
import freechips.rocketchip.util.DontTouch

class TLMMIOExampleSystem(implicit p: Parameters) extends RocketCoreplex
    with HasAsyncExtInterrupts
    with HasMasterAXI4MemPort
    with HasMasterTLMMIOPort
    with HasSlaveAXI4Port
    with HasPeripheryBootROM
    with HasSystemErrorSlave {
  override lazy val module = new TLMMIOExampleSystemModule(this)
}

class TLMMIOExampleSystemModule[+L <: TLMMIOExampleSystem](_outer: L) extends RocketCoreplexModule(_outer)
    with HasRTCModuleImp
    with HasExtInterruptsModuleImp
    with HasMasterAXI4MemPortModuleImp
    with HasMasterTLMMIOPortModuleImp
    with HasSlaveAXI4PortModuleImp
    with HasPeripheryBootROMModuleImp
    with DontTouch

class TLMMIOTieoffHarness(implicit p: Parameters) extends Module {
  val io = new Bundle {
    val success = Bool(OUTPUT)
  }

  val dut = Module(LazyModule(new TLMMIOExampleSystem).module)
  dut.reset := reset | dut.debug.ndreset

  dut.dontTouchPorts()
  dut.tieOffInterrupts()
  dut.connectSimAXIMem()
  dut.tieOffTLMMIO()
  dut.tieOffAXI4SlavePort()
  dut.connectDebug(clock, reset, io.success)
}

object EmitTLMMIOTieoffHarness extends App {
  require(args.size == 1, "usage: EmitTLMMIOTieoffHarness <target-dir>")
  implicit val p: Parameters = Parameters.root((new TinyConfig).toInstance)
  val targetDir = new File(args(0))
  if (!targetDir.exists()) targetDir.mkdirs()
  val circuit = chisel3.Driver.elaborate(() => new TLMMIOTieoffHarness)
  chisel3.Driver.dumpFirrtl(circuit, Some(new File(targetDir, "TLMMIOTieoffHarness.fir")))
}
EOF

rm -rf riscv-tools torture .git/modules/riscv-tools .git/modules/torture

SBT_FLAGS=(
  -Dsbt.log.noformat=true
  -Dsbt.override.build.repos=true
  -Dsbt.repository.config="${REPO_FILE}"
  -no-colors
)

ensure_firrtl_local() {
  if [[ -f "${LOCAL_FIRRTL_JAR}" ]]; then
    return 0
  fi

  (
    cd /home/rocket-chip/firrtl || exit 1
    timeout 1100 sbt "${SBT_FLAGS[@]}" publishLocal >"${FIRRTL_LOG}" 2>&1
  )
}

run_probe() {
  rm -rf "${RUN_DIR}"
  mkdir -p "${RUN_DIR}"
  ROCKETCHIP_ADDONS=".hwe-tlmmio/addon" \
    timeout 1100 sbt "${SBT_FLAGS[@]}" \
    "runMain hwebench.EmitTLMMIOTieoffHarness ${RUN_DIR}" >"${RUN_LOG}" 2>&1
}

extract_module_slice() {
  [[ -f "${FIR_FILE}" ]] || return 1
  awk '
    /^  module TLMMIOExampleSystem :/ { inmod = 1 }
    /^  (module|extmodule) / && inmod && $0 !~ /^  module TLMMIOExampleSystem :/ { exit }
    inmod { print }
  ' "${FIR_FILE}" >"${MODULE_FIR}"
}

port_is_internally_wired() {
  extract_module_slice || return 1
  grep -Eq '^[[:space:]]+mmio_tl\.0( <-|\.)' "${MODULE_FIR}"
}

echo "HWE_BENCH_RESULTS_START"
if ensure_firrtl_local && run_probe && port_is_internally_wired; then
  echo "TEST: tl_mmio_port_internal_wiring ... PASS"
  status=0
else
  tail -n 120 "${FIRRTL_LOG}" 2>/dev/null || true
  tail -n 120 "${RUN_LOG}" 2>/dev/null || true
  if [[ -f "${MODULE_FIR}" ]]; then
    grep -n "mmio_tl" "${MODULE_FIR}" | sed -n '1,40p' || true
  elif [[ -f "${FIR_FILE}" ]]; then
    grep -n "mmio_tl" "${FIR_FILE}" | sed -n '1,40p' || true
  fi
  echo "TEST: tl_mmio_port_internal_wiring ... FAIL"
  status=1
fi
echo "HWE_BENCH_RESULTS_END"

exit "${status}"
