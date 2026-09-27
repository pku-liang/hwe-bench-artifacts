#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export RISCV="${RISCV:-/tools/riscv}"
export RISCV_HOME="${RISCV_HOME:-$RISCV}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/verilator/bin:/tools/riscv/bin:$PATH"

OUT_DIR=/home/rocket-chip/.tbgen-out
TEST_NAME=csr-decodewidth-multiport
SBT_RC=0
RESULT=FAIL

mkdir -p src/main/scala/tbgen

cat > src/main/scala/tbgen/CSRDecodeIOTb.scala <<'EOF'
package freechips.rocketchip.tbgen

import Chisel._
import chisel3.internal.sourceinfo.UnlocatableSourceInfo

import java.io.File

import freechips.rocketchip.config.{Config, Parameters}
import freechips.rocketchip.coreplex._
import freechips.rocketchip.diplomacy._
import freechips.rocketchip.rocket._
import freechips.rocketchip.tile._
import freechips.rocketchip.tilelink._

class CSRDecodeIOTop(implicit p: Parameters) extends Module {
  val io = IO(new CSRFileIO)
}

object CSRDecodeIOMain extends App {
  val targetDir = if (args.nonEmpty) args(0) else "generated-src/csr-decode-io"

  val config = new Config((site, here, up) => {
    case XLen => 64
    case PgLevels => 3
    case ASIdBits => 0
    case MaxHartIdBits => 1
    case TileKey => RocketTileParams(
      core = new RocketCoreParams() {
        override val decodeWidth: Int = 2
      },
      icache = Some(ICacheParams()),
      dcache = Some(DCacheParams()),
      rocc = Nil,
      btb = None,
      trace = false,
      hartid = 0)
    case SharedMemoryTLEdge =>
      new TLEdgeOut(
        client = TLClientPortParameters(Seq(TLClientParameters(
          name = "csr-decode-io",
          sourceId = IdRange(0, 1)))),
        manager = TLManagerPortParameters(Seq(TLManagerParameters(
          address = Seq(AddressSet(0x80000000L, 0x0fffffffL)),
          regionType = RegionType.UNCACHED,
          executable = true,
          supportsGet = TransferSizes(1, 8),
          supportsPutFull = TransferSizes(1, 8),
          supportsPutPartial = TransferSizes(1, 8))),
          beatBytes = 8),
        params = Parameters.empty,
        sourceInfo = UnlocatableSourceInfo)
  })

  val params = Parameters.root(config.toInstance)
  val circuit = Driver.elaborate(() => new CSRDecodeIOTop()(params))
  Driver.dumpFirrtl(circuit, Some(new File(targetDir, "CSRDecodeIOTop.fir")))
}
EOF

rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

timeout 900 /usr/local/bin/sbt -Dsbt.log.noformat=true -DfirrtlVersion=1.0-SNAPSHOT_2017-10-06 \
  "runMain freechips.rocketchip.tbgen.CSRDecodeIOMain $OUT_DIR" || SBT_RC=$?

if [[ "$SBT_RC" -eq 0 ]] && grep -Eq 'decode : .*\[2\]' "$OUT_DIR/CSRDecodeIOTop.fir"; then
  RESULT=PASS
else
  RESULT=FAIL
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: $TEST_NAME ... $RESULT"
echo "HWE_BENCH_RESULTS_END"

if [[ "$RESULT" == PASS ]]; then
  exit 0
fi

exit 1
