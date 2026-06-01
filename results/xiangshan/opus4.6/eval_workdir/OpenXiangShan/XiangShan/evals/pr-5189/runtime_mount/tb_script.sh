#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
if [ -f .mill-version ]; then
  export MILL_VERSION="$(cat .mill-version)"
fi

rm -rf out
mkdir -p src/test/scala/xiangshan/cache/mmu

cat > src/test/scala/xiangshan/cache/mmu/TLBOnlyS2GpaddrTest.scala <<'EOF'
package xiangshan.cache.mmu

import chisel3._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan._

class OnlyStage2ITlbHarness(implicit val p: Parameters) extends Module with HasXSParameter {
  val io = IO(new Bundle {
    val reqValid = Input(Bool())
    val ptwRespValid = Input(Bool())
    val vaddr = Input(UInt(VAddrBits.W))
    val respValid = Output(Bool())
    val miss = Output(Bool())
    val gpfInstr = Output(Bool())
    val gpaddr = Output(UInt(XLEN.W))
  })

  private val tlb = Module(new TLB(1, nRespDups = 1, Seq(false), p(XSCoreParamsKey).itlbParameters))
  private val reqBits = WireInit(0.U.asTypeOf(new TlbReq))
  private val ptwRespBits = WireInit(0.U.asTypeOf(new PtwRespS2withMemIdx))

  tlb.io.hartId := 0.U
  tlb.io.sfence := 0.U.asTypeOf(tlb.io.sfence)
  tlb.io.csr := 0.U.asTypeOf(tlb.io.csr)
  tlb.io.csr.priv.virt := true.B
  tlb.io.csr.priv.imode := 1.U
  tlb.io.csr.hgatp.mode := 9.U
  tlb.io.csr.hgatp.vmid := 0.U
  tlb.io.csr.vsatp.mode := 0.U
  tlb.io.flushPipe(0) := false.B
  tlb.io.redirect := 0.U.asTypeOf(tlb.io.redirect)

  reqBits.vaddr := io.vaddr
  reqBits.fullva := 0.U
  reqBits.checkfullva := false.B
  reqBits.cmd := 2.U
  reqBits.hyperinst := false.B
  reqBits.hlvx := false.B
  reqBits.size := 2.U
  reqBits.kill := false.B
  reqBits.isPrefetch := false.B
  reqBits.no_translate := false.B

  tlb.io.requestor(0).req.valid := io.reqValid
  tlb.io.requestor(0).req.bits := reqBits
  tlb.io.requestor(0).req_kill := false.B
  tlb.io.requestor(0).resp.ready := true.B

  ptwRespBits.s2xlate := 2.U
  ptwRespBits.s2.entry.tag := io.vaddr(VAddrBits - 1, 12)
  ptwRespBits.s2.entry.vmid.get := 0.U
  ptwRespBits.s2.entry.level.get := 0.U
  ptwRespBits.s2.entry.n.get := 0.U
  ptwRespBits.s2.entry.ppn := 0.U
  ptwRespBits.s2.entry.pbmt := 0.U
  ptwRespBits.s2.entry.prefetch := false.B
  ptwRespBits.s2.entry.v := true.B
  ptwRespBits.s2.entry.perm.get.a := true.B
  ptwRespBits.s2.entry.perm.get.x := true.B
  ptwRespBits.s2.gpf := false.B
  ptwRespBits.s2.gaf := false.B

  tlb.io.ptw.req(0).ready := true.B
  tlb.io.ptw.resp.valid := io.ptwRespValid
  tlb.io.ptw.resp.bits := ptwRespBits

  io.respValid := tlb.io.requestor(0).resp.valid
  io.miss := tlb.io.requestor(0).resp.bits.miss
  io.gpfInstr := tlb.io.requestor(0).resp.bits.excp(0).gpf.instr
  io.gpaddr := tlb.io.requestor(0).resp.bits.gpaddr(0)
}

class TLBOnlyS2GpaddrTest extends XSTester with UseVerilatorBackend {
  behavior of "TLB onlyStage2 gpaddr"

  it should "keep onlyStage2 gpaddr equal to the raw guest virtual address" in {
    val badVaddr = (BigInt(1) << 49) | BigInt("1234", 16)
    val tlbConfig = config.alter((site, here, up) => {
      case PerfCounterOptionsKey => PerfCounterOptions(false, false, XSPerfLevel.CRITICAL, 0)
      case LogUtilsOptionsKey => LogUtilsOptions(false, false, false, false)
    })

    test(new OnlyStage2ITlbHarness()(tlbConfig)).withAnnotations(testAnnos) { dut =>
      dut.io.reqValid.poke(false.B)
      dut.io.ptwRespValid.poke(false.B)
      dut.io.vaddr.poke(badVaddr.U)

      dut.clock.step(1)

      dut.io.reqValid.poke(true.B)
      dut.io.ptwRespValid.poke(true.B)
      dut.clock.step(1)

      dut.io.reqValid.poke(false.B)
      dut.io.ptwRespValid.poke(false.B)

      dut.io.respValid.expect(true.B)
      dut.io.miss.expect(false.B)
      dut.io.gpfInstr.expect(false.B)
      dut.io.gpaddr.expect(badVaddr.U)
    }
  }
}
EOF

log_file=/home/xiangshan/tlb_onlys2_gpaddr_test.log
rm -f "$log_file"

set +e
timeout 1200 mill -i xiangshan.test.testOnly xiangshan.cache.mmu.TLBOnlyS2GpaddrTest >"$log_file" 2>&1
status=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$status" -eq 0 ]; then
  echo "TEST: tlb_onlystage2_gpaddr ... PASS"
else
  echo "TEST: tlb_onlystage2_gpaddr ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

tail -n 200 "$log_file"
exit "$status"
