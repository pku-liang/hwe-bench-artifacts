#!/bin/bash
set -uo pipefail

TEST_NAME="dcache_lrsc_block_duration"
TEST_FILE="/home/xiangshan/src/test/scala/cache/MainPipeLrscTest.scala"
MAINPIPE_FILE="/home/xiangshan/src/main/scala/xiangshan/cache/dcache/mainpipe/MainPipe.scala"
RUN_LOG="/home/xiangshan/.hwe_bench_${TEST_NAME}.log"

emit_result() {
  local result="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${result}"
  echo "HWE_BENCH_RESULTS_END"
}

if ! cd /home/xiangshan; then
  emit_result "FAIL"
  exit 1
fi

if [ -z "${JAVA_HOME:-}" ] && [ -d /usr/lib/jvm/java-11-openjdk-amd64 ]; then
  export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
  export PATH="$JAVA_HOME/bin:$PATH"
fi

if [ -z "${MILL_VERSION:-}" ] && [ -f .mill-version ]; then
  export MILL_VERSION="$(cat .mill-version)"
fi

mkdir -p "$(dirname "$TEST_FILE")"

if ! python3 - <<'PY'
from pathlib import Path

mainpipe = Path("/home/xiangshan/src/main/scala/xiangshan/cache/dcache/mainpipe/MainPipe.scala")
text = mainpipe.read_text()

def replace_once(src: str, old: str, new: str) -> str:
    if old not in src:
        raise SystemExit(f"pattern not found: {old}")
    return src.replace(old, new, 1)

if "import chisel3.util.experimental.BoringUtils" not in text:
    text = replace_once(
        text,
        "import chisel3.util._\n",
        "import chisel3.util._\nimport chisel3.util.experimental.BoringUtils\n"
    )

if "lrscTestOverrideValid" not in text:
    marker = "  val lrsc_addr = Reg(UInt())\n"
    insert = marker + "\n" + """  val lrscTestOverrideValid = WireInit(false.B)
  val lrscTestOverrideLr = WireInit(false.B)
  val lrscTestOverrideSc = WireInit(false.B)
  val lrscTestOverrideCanDoAmo = WireInit(false.B)
  val lrscTestOverrideAddr = WireInit(0.U(PAddrBits.W))
  BoringUtils.addSink(lrscTestOverrideValid, "mainpipe_lrsc_override_valid")
  BoringUtils.addSink(lrscTestOverrideLr, "mainpipe_lrsc_override_lr")
  BoringUtils.addSink(lrscTestOverrideSc, "mainpipe_lrsc_override_sc")
  BoringUtils.addSink(lrscTestOverrideCanDoAmo, "mainpipe_lrsc_override_can_do_amo")
  BoringUtils.addSink(lrscTestOverrideAddr, "mainpipe_lrsc_override_addr")
"""
    text = replace_once(text, marker, insert)

if "val lrscStateValid" not in text:
    anchor = "  val s3_can_do_amo_write = s3_can_do_amo && isWrite(s3_req.cmd) && !s3_sc_fail && !s3_cas_fail\n"
    insert = anchor + "\n" + """  val lrscStateValid = Mux(lrscTestOverrideValid, lrscTestOverrideValid, s3_valid)
  val lrscStateLr = Mux(lrscTestOverrideValid, lrscTestOverrideLr, s3_lr)
  val lrscStateSc = Mux(lrscTestOverrideValid, lrscTestOverrideSc, s3_sc)
  val lrscStateCanDoAmo = Mux(lrscTestOverrideValid, lrscTestOverrideCanDoAmo, s3_can_do_amo)
  val lrscStateAddr = Mux(lrscTestOverrideValid, lrscTestOverrideAddr, s3_req.addr)
"""
    text = replace_once(text, anchor, insert)

text = replace_once(text, "when (s3_valid && (s3_lr || s3_sc)) {", "when (lrscStateValid && (lrscStateLr || lrscStateSc)) {")
text = replace_once(text, "when (s3_can_do_amo && s3_lr) {", "when (lrscStateCanDoAmo && lrscStateLr) {")
text = replace_once(text, "lrsc_addr := get_block_addr(s3_req.addr)", "lrsc_addr := get_block_addr(lrscStateAddr)")

mainpipe.write_text(text)
PY
then
  emit_result "FAIL"
  exit 1
fi

cat > "$TEST_FILE" <<'EOF'
package cache

import chisel3._
import chisel3.util.experimental.BoringUtils
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.must.Matchers
import top.DefaultConfig
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.cache._
import xiangshan.{DebugOptionsKey, XSCoreParamsKey, XSTileKey}

class MainPipeLrscHarness(implicit p: Parameters) extends DCacheModule {
  val io = IO(new Bundle {
    val overrideValid = Input(Bool())
    val overrideLr = Input(Bool())
    val overrideSc = Input(Bool())
    val overrideCanDoAmo = Input(Bool())
    val overrideAddr = Input(UInt(PAddrBits.W))
    val blockLr = Output(Bool())
  })

  BoringUtils.addSource(io.overrideValid, "mainpipe_lrsc_override_valid")
  BoringUtils.addSource(io.overrideLr, "mainpipe_lrsc_override_lr")
  BoringUtils.addSource(io.overrideSc, "mainpipe_lrsc_override_sc")
  BoringUtils.addSource(io.overrideCanDoAmo, "mainpipe_lrsc_override_can_do_amo")
  BoringUtils.addSource(io.overrideAddr, "mainpipe_lrsc_override_addr")

  val dut = Module(new MainPipe)

  dut.io.probe_req.valid := false.B
  dut.io.probe_req.bits := 0.U.asTypeOf(dut.io.probe_req.bits)
  dut.io.refill_req.valid := false.B
  dut.io.refill_req.bits := 0.U.asTypeOf(dut.io.refill_req.bits)
  dut.io.store_req.valid := false.B
  dut.io.store_req.bits := 0.U.asTypeOf(dut.io.store_req.bits)
  dut.io.atomic_req.valid := false.B
  dut.io.atomic_req.bits := 0.U.asTypeOf(dut.io.atomic_req.bits)

  dut.io.miss_req.ready := true.B
  dut.io.miss_resp := 0.U.asTypeOf(dut.io.miss_resp)
  dut.io.refill_info.valid := false.B
  dut.io.refill_info.bits := 0.U.asTypeOf(dut.io.refill_info.bits)
  dut.io.wbq_block_miss_req := false.B
  dut.io.wb.ready := true.B
  dut.io.wb_ready_dup.foreach(_ := true.B)

  dut.io.data_read := 0.U.asTypeOf(dut.io.data_read)
  dut.io.data_readline.ready := true.B
  dut.io.data_resp := 0.U.asTypeOf(dut.io.data_resp)
  dut.io.readline_error_delayed := false.B
  dut.io.data_write.ready := true.B
  dut.io.data_write_ready_dup.foreach(_ := true.B)

  dut.io.meta_read.ready := true.B
  dut.io.meta_resp := 0.U.asTypeOf(dut.io.meta_resp)
  dut.io.meta_write.ready := true.B
  dut.io.extra_meta_resp := 0.U.asTypeOf(dut.io.extra_meta_resp)
  dut.io.error_flag_write.ready := true.B
  dut.io.prefetch_flag_write.ready := true.B
  dut.io.access_flag_write.ready := true.B

  dut.io.tag_read.ready := true.B
  dut.io.tag_resp := 0.U.asTypeOf(dut.io.tag_resp)
  dut.io.tag_write.ready := true.B
  dut.io.tag_write_ready_dup.foreach(_ := true.B)

  dut.io.replace_way.way := 0.U
  dut.io.replace_block := false.B
  dut.io.sms_agt_evict_req.ready := true.B

  dut.io.invalid_resv_set := false.B
  dut.io.pseudo_error.valid := false.B
  dut.io.pseudo_error.bits := 0.U.asTypeOf(dut.io.pseudo_error.bits)
  dut.io.force_write := false.B

  io.blockLr := dut.io.block_lr
}

class MainPipeLrscBlockTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  private val baseConfig = new DefaultConfig
  implicit val defaultConfig: Parameters = baseConfig.alterPartial {
    case XSCoreParamsKey => baseConfig(XSTileKey).head.copy()
    case PerfCounterOptionsKey => PerfCounterOptions(
      enablePerfPrint = false,
      enablePerfDB = false,
      perfLevel = XSPerfLevel.CRITICAL,
      perfDBHartID = 0
    )
  }.alter((site, here, up) => {
    case LogUtilsOptionsKey => LogUtilsOptions(
      here(DebugOptionsKey).EnableDebug,
      here(DebugOptionsKey).EnablePerfDebug,
      here(DebugOptionsKey).FPGAPlatform
    )
  })

  behavior of "MainPipe LRSC block"

  it should "keep blocking LR while the reservation set is still alive" in {
    test(new MainPipeLrscHarness) { c =>
      c.io.overrideValid.poke(false.B)
      c.io.overrideLr.poke(false.B)
      c.io.overrideSc.poke(false.B)
      c.io.overrideCanDoAmo.poke(false.B)
      c.io.overrideAddr.poke("h1000".U)
      c.io.blockLr.expect(false.B)

      c.io.overrideValid.poke(true.B)
      c.io.overrideLr.poke(true.B)
      c.io.overrideCanDoAmo.poke(true.B)
      c.clock.step()

      c.io.overrideValid.poke(false.B)
      c.io.overrideLr.poke(false.B)
      c.io.overrideCanDoAmo.poke(false.B)
      c.clock.step(56)
      c.io.blockLr.expect(true.B)
      c.clock.step(8)
      c.io.blockLr.expect(false.B)
    }
  }
}
EOF

set +e
mill -i -Djvm-xmx=8G -Djvm-xss=64m xiangshan.test.testOnly cache.MainPipeLrscBlockTest 2>&1 | tee "$RUN_LOG"
status=${PIPESTATUS[0]}
set -e

if [ "$status" -eq 0 ]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit "$status"
