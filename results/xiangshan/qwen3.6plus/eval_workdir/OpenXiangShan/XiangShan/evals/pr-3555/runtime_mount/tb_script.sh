#!/bin/bash
set -euo pipefail

cd /home/xiangshan || exit 1
source /etc/xiangshan_tools_path.sh 2>/dev/null || true

TEST_NAME="storeunit-misalign-gpaddr"
TEST_CLASS="xiangshan.mem.StoreUnitMisalignGpaddrTest"
TEST_SRC="src/test/scala/xiangshan/mem/StoreUnitMisalignGpaddrTest.scala"
LOG_DIR="build/StoreUnitMisalignGpaddrTest"
COMPILE_LOG="${LOG_DIR}/compile.log"
RUN_LOG="${LOG_DIR}/run.log"

export HOME=/home/xiangshan
export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export XDG_CACHE_HOME=/home/xiangshan/.cache
export COURSIER_CACHE=/home/xiangshan/.cache/coursier
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"
export PATH="$JAVA_HOME/bin:/usr/local/bin:$PATH"
export MILL_NO_SERVER=1
export MILL_VERSION="${MILL_VERSION:-$(tr -d ' \t\r\n' < .mill-version)}"

MILL_BIN="/usr/local/bin/mill"
if [[ ! -x "$MILL_BIN" ]]; then
  MILL_BIN="mill"
fi

mkdir -p "$(dirname "$TEST_SRC")" "$LOG_DIR" "$XDG_CACHE_HOME" "$COURSIER_CACHE"

RESULT_EMITTED=0

cleanup() {
  local rc=$?
  if [[ "$rc" -ne 0 ]]; then
    echo "tb_script exited with status ${rc}" >&2
    for log_file in "$RUN_LOG" "$COMPILE_LOG"; do
      if [[ -f "$log_file" ]]; then
        echo "--- tail of ${log_file} ---" >&2
        tail -n 120 "$log_file" >&2 || true
      fi
    done
    if [[ "$RESULT_EMITTED" -eq 0 ]]; then
      echo "HWE_BENCH_RESULTS_START"
      echo "TEST: ${TEST_NAME} ... FAIL"
      echo "HWE_BENCH_RESULTS_END"
    fi
  fi
}
trap cleanup EXIT

run_logged() {
  local log_file="$1"
  shift

  rm -f "$log_file"
  set +e
  "$@" 2>&1 | tee "$log_file"
  local cmd_status=${PIPESTATUS[0]}
  set -e
  return "$cmd_status"
}

cat > "$TEST_SRC" <<'SCALA'
package xiangshan.mem

import chisel3._
import chisel3.util._
import chiseltest._
import firrtl2.options.TargetDirAnnotation
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import top.DefaultConfig
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey}
import xiangshan.ExceptionNO._
import xiangshan._
import xiangshan.backend.fu.FuType
import xiangshan.backend.regfile.IntPregParams

class StoreUnitMisalignGpaddrHarness(implicit val p: Parameters) extends Module with HasXSParameter {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val tlbGpaddr = Input(UInt(GPAddrBits.W))
    val tlbPaddr = Input(UInt(PAddrBits.W))
    val guestPageFault = Input(Bool())
    val outValid = Output(Bool())
    val outGpaddr = Output(UInt(GPAddrBits.W))
    val outGuestPageFault = Output(Bool())
  })

  val timer = WireInit(0.U(64.W)).suggestName("timer")
  val logEnable = WireInit(false.B).suggestName("logEnable")
  val clean = WireInit(false.B).suggestName("clean")
  val dump = WireInit(false.B).suggestName("dump")
  dontTouch(timer)
  dontTouch(logEnable)
  dontTouch(clean)
  dontTouch(dump)

  val dut = Module(new StoreUnit)

  val redirect = WireInit(0.U.asTypeOf(dut.io.redirect))
  dut.io.redirect := redirect

  val csrCtrl = WireInit(0.U.asTypeOf(dut.io.csrCtrl))
  csrCtrl.hd_misalign_st_enable := true.B
  dut.io.csrCtrl := csrCtrl

  dut.io.stin.valid := false.B
  dut.io.stin.bits := 0.U.asTypeOf(dut.io.stin.bits)
  dut.io.vecstin.valid := false.B
  dut.io.vecstin.bits := 0.U.asTypeOf(dut.io.vecstin.bits)
  dut.io.vec_isFirstIssue := false.B
  dut.io.prefetch_req.valid := false.B
  dut.io.prefetch_req.bits := 0.U.asTypeOf(dut.io.prefetch_req.bits)

  val misalignReq = WireInit(0.U.asTypeOf(dut.io.misalign_stin.bits))
  misalignReq.vaddr := "h1003".U
  misalignReq.mask := "hff".U
  misalignReq.data := "h55".U
  misalignReq.uop.fuType := FuType.stu.U
  misalignReq.uop.fuOpType := LSUOpType.sd

  dut.io.misalign_stin.valid := io.start
  dut.io.misalign_stin.bits := misalignReq

  val tlbGpaddrReg = RegEnable(io.tlbGpaddr, 0.U(GPAddrBits.W), io.start)
  val tlbPaddrReg = RegEnable(io.tlbPaddr, 0.U(PAddrBits.W), io.start)
  val guestPageFaultReg = RegEnable(io.guestPageFault, false.B, io.start)

  dut.io.tlb.req.ready := true.B

  val tlbResp = WireInit(0.U.asTypeOf(dut.io.tlb.resp.bits))
  tlbResp.paddr(0) := tlbPaddrReg
  tlbResp.gpaddr(0) := tlbGpaddrReg
  tlbResp.miss := false.B
  tlbResp.memidx.is_st := true.B
  tlbResp.excp(0).gpf.st := guestPageFaultReg
  dut.io.tlb.resp.valid := RegNext(io.start, false.B)
  dut.io.tlb.resp.bits := tlbResp

  val dcacheResp = WireInit(0.U.asTypeOf(dut.io.dcache.resp.bits))
  dut.io.dcache.req.ready := true.B
  dut.io.dcache.resp.valid := false.B
  dut.io.dcache.resp.bits := dcacheResp

  val pmpResp = WireInit(0.U.asTypeOf(dut.io.pmp))
  dut.io.pmp := pmpResp

  dut.io.stout.ready := true.B
  dut.io.vecstout.ready := true.B

  val triggerBundle = WireInit(0.U.asTypeOf(dut.io.fromCsrTrigger))
  dut.io.fromCsrTrigger := triggerBundle

  io.outValid := dut.io.misalign_stout.valid
  io.outGpaddr := dut.io.misalign_stout.bits.gpaddr
  io.outGuestPageFault := dut.io.misalign_stout.bits.uop.exceptionVec(storeGuestPageFault)
}

class StoreUnitMisalignGpaddrTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  val defaultConfig = new DefaultConfig

  implicit val config: Parameters = defaultConfig.alterPartial {
    case XSCoreParamsKey => defaultConfig(XSTileKey).head.copy(
      intPreg = IntPregParams(
        numEntries = 64,
        numRead = Some(14),
        numWrite = Some(8),
      ),
    )
    case LogUtilsOptionsKey => LogUtilsOptions(
      enableDebug = false,
      enablePerf = false,
      fpgaPlatform = false
    )
    case PerfCounterOptionsKey => PerfCounterOptions(
      enablePerfPrint = false,
      enablePerfDB = false,
      perfDBHartID = 0
    )
  }

  behavior of "StoreUnit misalign buffer replay"

  it should "forward the TLB gpaddr on a guest page fault" in {
    test(new StoreUnitMisalignGpaddrHarness()(config)).withAnnotations(Seq(
      TargetDirAnnotation("build/StoreUnitMisalignGpaddrTest")
    )) { dut =>
      val expectedGpaddr = "h12345000".U
      val expectedPaddr = "h40003000".U

      dut.io.start.poke(false.B)
      dut.io.tlbGpaddr.poke(0.U)
      dut.io.tlbPaddr.poke(0.U)
      dut.io.guestPageFault.poke(false.B)
      dut.clock.step()

      dut.io.tlbGpaddr.poke(expectedGpaddr)
      dut.io.tlbPaddr.poke(expectedPaddr)
      dut.io.guestPageFault.poke(true.B)
      dut.io.start.poke(true.B)
      dut.clock.step()

      dut.io.start.poke(false.B)
      dut.clock.step()

      dut.io.outValid.expect(true.B)
      dut.io.outGuestPageFault.expect(true.B)
      dut.io.outGpaddr.expect(expectedGpaddr)
    }
  }
}
SCALA

status=0

if run_logged "$COMPILE_LOG" \
  timeout --foreground 1200s env MILL_VERSION="$MILL_VERSION" "$MILL_BIN" --no-server xiangshan.test.compile; then
  :
else
  status=$?
fi

if [[ "$status" -eq 0 ]]; then
  if run_logged "$RUN_LOG" \
    timeout --foreground 1200s env MILL_VERSION="$MILL_VERSION" "$MILL_BIN" --no-server xiangshan.test.testOnly "$TEST_CLASS"; then
    :
  else
    status=$?
  fi
fi

echo "HWE_BENCH_RESULTS_START"
if [[ "$status" -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
  if [[ "$status" -eq 124 ]]; then
    echo "Timed out after 1200 seconds" >&2
  fi
fi
echo "HWE_BENCH_RESULTS_END"
RESULT_EMITTED=1

exit "$status"
