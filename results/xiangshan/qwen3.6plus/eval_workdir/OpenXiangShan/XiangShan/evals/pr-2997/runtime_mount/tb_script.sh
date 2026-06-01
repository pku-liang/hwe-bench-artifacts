#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

TEST_NAME="frontend_fallthrough_address_regression"
TEST_FILE="/home/xiangshan/src/test/scala/xiangshan/FallThroughAddressRegressionMain.scala"
GEN_DIR="/home/xiangshan/build/fallthrough-regression"
GEN_V="${GEN_DIR}/FallThroughAddressProbe.v"
LOG_FILE="/home/xiangshan/${TEST_NAME}.log"

mkdir -p "$(dirname "${TEST_FILE}")"

cat > "${TEST_FILE}" <<'EOF'
package xiangshan

import chisel3._
import chisel3.stage.ChiselGeneratorAnnotation
import chisel3.util.log2Ceil
import org.chipsalliance.cde.config.Parameters
import top.{ArgParser, DefaultConfig}
import types.ChiselStage
import xiangshan.backend.regfile.IntPregParams
import xiangshan.frontend.{FTBEntry, FetchRequestBundle, Ftq_RF_Components, FullBranchPrediction, HasBPUConst}
import xiangshan.frontend.icache.HasICacheParameters

class FallThroughAddressProbe(implicit val p: Parameters) extends RawModule with HasBPUConst with HasICacheParameters {
  private val splitBit = log2Ceil(PredictWidth) + instOffsetBits

  val nextStartAddr = IO(Output(UInt(VAddrBits.W)))
  val expectedNextStartAddr = IO(Output(UInt(VAddrBits.W)))
  val fallThruError = IO(Output(Bool()))
  val fallThroughAddr = IO(Output(UInt(VAddrBits.W)))
  val expectedFallThroughAddr = IO(Output(UInt(VAddrBits.W)))
  val pass = IO(Output(Bool()))

  val ftq = WireDefault(0.U.asTypeOf(new Ftq_RF_Components))
  ftq.startAddr := (BigInt(3) << splitBit).U(VAddrBits.W)
  ftq.nextLineAddr := (BigInt(5) << splitBit).U(VAddrBits.W)
  ftq.fallThruError := true.B

  val req = WireDefault(0.U.asTypeOf(new FetchRequestBundle))
  req.fromFtqPcBundle(ftq)
  nextStartAddr := req.nextStartAddr
  expectedNextStartAddr := (BigInt(4) << splitBit).U(VAddrBits.W)

  val entry = WireDefault(0.U.asTypeOf(new FTBEntry))
  entry.valid := true.B
  entry.carry := true.B
  entry.pftAddr := 1.U

  val pred = WireDefault(0.U.asTypeOf(new FullBranchPrediction))
  pred.fromFtbEntry(entry, 0.U(VAddrBits.W))
  pred.hit := true.B

  fallThruError := pred.fallThruError
  fallThroughAddr := pred.fallThroughAddr
  expectedFallThroughAddr := (FetchWidth * 4).U(VAddrBits.W)
  pass := nextStartAddr === expectedNextStartAddr && fallThruError && fallThroughAddr === expectedFallThroughAddr
}

object FallThroughAddressProbeMain extends App {
  ArgParser.parse(args)
  val defaultConfig = new DefaultConfig
  val testConfig = defaultConfig.alterPartial {
    case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy(
      intPreg = IntPregParams(
        numEntries = 64,
        numRead = Some(14),
        numWrite = Some(8),
      ),
    )
  }.alter((site, here, up) => {
    case DebugOptionsKey => up(DebugOptionsKey).copy(FPGAPlatform = true)
  })

  (new ChiselStage).execute(args, Seq(
    ChiselGeneratorAnnotation(() => new FallThroughAddressProbe()(testConfig))
  ))
}
EOF

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export MILL_VERSION=0.11.8
export RISCV_HOME=/tools/riscv
export VERILATOR_ROOT=/tools/verilator
export VERILATOR_BIN=verilator_bin
export PATH="${JAVA_HOME}/bin:/tools/bin:/tools/mill/bin:${VERILATOR_ROOT}/bin:${RISCV_HOME}/bin:${PATH}"
MILL_BIN="/tools/mill/bin/mill-${MILL_VERSION}"

status=0
rm -rf "${GEN_DIR}"

timeout 1200s "${MILL_BIN}" -i xiangshan[chisel].test.runMain \
  xiangshan.FallThroughAddressProbeMain \
  -td "${GEN_DIR}" \
  --target verilog >"${LOG_FILE}" 2>&1 || status=$?

if [ "${status}" -eq 0 ]; then
  if [ ! -f "${GEN_V}" ]; then
    echo "[ERROR] Generated Verilog not found: ${GEN_V}" >>"${LOG_FILE}"
    status=1
  else
    {
      echo
      echo "[INFO] Key assignments from ${GEN_V}"
      grep -nE "assign (nextStartAddr|expectedNextStartAddr|fallThruError|fallThroughAddr|expectedFallThroughAddr|pass)" "${GEN_V}" || true
    } >>"${LOG_FILE}"
    if ! grep -q "assign pass = 1'h1;" "${GEN_V}"; then
      echo "[ERROR] Elaborated probe did not match the expected fall-through behavior" >>"${LOG_FILE}"
      status=1
    fi
  fi
fi

cat "${LOG_FILE}"

echo "HWE_BENCH_RESULTS_START"
if [ "${status}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${status}"
