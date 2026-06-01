#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 1

TEST_NAME="tlb_bitmap_sfence"
TEST_CLASS="xiangshan.cache.mmu.TLBBitmapSfenceTest"
TEST_FILE="src/test/scala/xiangshan/cache/mmu/TLBBitmapSfenceTest.scala"

mkdir -p "$(dirname "$TEST_FILE")"

cat > "$TEST_FILE" <<'EOF'
package xiangshan.cache.mmu

import chisel3._
import chisel3.util._
import chiseltest._
import org.chipsalliance.cde.config.Parameters
import utility.{LogUtilsOptions, LogUtilsOptionsKey, PerfCounterOptions, PerfCounterOptionsKey, XSPerfLevel}
import xiangshan.{SfenceBundle, TlbCsrBundle, XSTester}

class TLBBitmapSfenceHarness(implicit p: Parameters) extends TlbModule {
  val io = IO(new Bundle {
    val asid = Input(UInt(asidLen.W))
    val bitmapEnable = Input(Bool())
    val refillValid = Input(Bool())
    val refillVpn = Input(UInt(vpnLen.W))
    val refillPpn = Input(UInt(ppnLen.W))
    val lookupValid = Input(Bool())
    val lookupVpn = Input(UInt(vpnLen.W))
    val lookupRespValid = Output(Bool())
    val lookupHit = Output(Bool())
    val flushValid = Input(Bool())
    val flushVpn = Input(UInt(vpnLen.W))
  })

  private def sectorOH(idx: UInt): Vec[Bool] = VecInit((0 until tlbcontiguous).map(i => idx === i.U))

  val dut = Module(new TLBFA("bitmap_sfence_test", 1, 1, 1, 1, false, true, true))

  dut.io.r.req(0).valid := io.lookupValid
  dut.io.r.req(0).bits.vpn := io.lookupVpn
  dut.io.r.req(0).bits.s2xlate := noS2xlate
  io.lookupRespValid := dut.io.r.resp(0).valid
  io.lookupHit := dut.io.r.resp(0).bits.hit

  val refill = WireDefault(0.U.asTypeOf(new PtwRespS2))
  refill.s2xlate := noS2xlate
  refill.s1.entry.tag := io.refillVpn(vpnLen - 1, sectortlbwidth)
  refill.s1.entry.asid := io.asid
  refill.s1.entry.level.foreach(_ := 0.U)
  refill.s1.entry.n.foreach(_ := 0.U)
  refill.s1.entry.pbmt := 0.U
  refill.s1.entry.ppn := io.refillPpn(ppnLen - 1, sectortlbwidth)
  refill.s1.entry.perm.get.r := true.B
  refill.s1.entry.perm.get.w := false.B
  refill.s1.entry.perm.get.x := false.B
  refill.s1.entry.perm.get.u := false.B
  refill.s1.entry.perm.get.g := false.B
  refill.s1.entry.perm.get.a := true.B
  refill.s1.entry.perm.get.d := true.B
  refill.s1.entry.v := true.B
  refill.s1.addr_low := io.refillVpn(sectortlbwidth - 1, 0)
  refill.s1.ppn_low := VecInit(Seq.fill(tlbcontiguous)(io.refillPpn(sectortlbwidth - 1, 0)))
  refill.s1.valididx := sectorOH(io.refillVpn(sectortlbwidth - 1, 0))
  refill.s1.pteidx := sectorOH(io.refillVpn(sectortlbwidth - 1, 0))
  refill.s1.pf := false.B
  refill.s1.af := false.B
  refill.s2.entry.level.foreach(_ := 0.U)
  refill.s2.entry.n.foreach(_ := 0.U)
  refill.s2.entry.vmid.foreach(_ := 0.U)
  refill.s2.entry.pbmt := 0.U
  refill.s2.entry.ppn := 0.U
  refill.s2.entry.perm.get.r := false.B
  refill.s2.entry.perm.get.w := false.B
  refill.s2.entry.perm.get.x := false.B
  refill.s2.entry.perm.get.u := false.B
  refill.s2.entry.perm.get.g := false.B
  refill.s2.entry.perm.get.a := false.B
  refill.s2.entry.perm.get.d := false.B
  refill.s2.entry.v := false.B
  refill.s2.gpf := false.B
  refill.s2.gaf := false.B
  dut.io.w.valid := io.refillValid
  dut.io.w.bits.wayIdx := 0.U
  dut.io.w.bits.data := refill

  val sfence = WireDefault(0.U.asTypeOf(new SfenceBundle))
  sfence.valid := io.flushValid
  sfence.bits.rs1 := false.B
  sfence.bits.rs2 := false.B
  sfence.bits.addr := io.flushVpn << offLen
  sfence.bits.id := io.asid
  dut.io.sfence := sfence

  val csr = WireDefault(0.U.asTypeOf(new TlbCsrBundle))
  csr.satp.asid := io.asid
  csr.hgatp.vmid := 0.U
  csr.mbmc.BME := io.bitmapEnable.asUInt
  csr.mbmc.CMODE := 0.U
  dut.io.csr := csr
}

class TLBBitmapSfenceTest extends XSTester {
  behavior of "TLB bitmap sfence"

  it should "flush a matching-asid entry even when the sfence address misses the stored 4KB sector in bitmap mode" in {
    val refillVpn = 0x100
    val flushVpn = 0x101
    val refillPpn = 0x12345
    val asid = 0x2a

    implicit val perfConfig: Parameters = config.alterPartial({
      case PerfCounterOptionsKey => PerfCounterOptions(false, false, XSPerfLevel.CRITICAL, 0)
      case LogUtilsOptionsKey => LogUtilsOptions(false, false, false, false)
    })

    test(new TLBBitmapSfenceHarness()(perfConfig)).withAnnotations(testAnnos) { c =>
      def clearInputs(): Unit = {
        c.io.refillValid.poke(false.B)
        c.io.refillVpn.poke(0.U)
        c.io.refillPpn.poke(0.U)
        c.io.lookupValid.poke(false.B)
        c.io.lookupVpn.poke(0.U)
        c.io.flushValid.poke(false.B)
        c.io.flushVpn.poke(0.U)
      }

      def lookup(vpn: BigInt): Boolean = {
        c.io.lookupValid.poke(true.B)
        c.io.lookupVpn.poke(vpn.U)
        c.clock.step()
        c.io.lookupRespValid.expect(true.B)
        val hit = c.io.lookupHit.peek().litToBoolean
        c.io.lookupValid.poke(false.B)
        c.io.lookupVpn.poke(0.U)
        c.clock.step()
        hit
      }

      clearInputs()
      c.io.asid.poke(asid.U)
      c.io.bitmapEnable.poke(true.B)
      c.clock.step()

      c.io.refillValid.poke(true.B)
      c.io.refillVpn.poke(refillVpn.U)
      c.io.refillPpn.poke(refillPpn.U)
      c.clock.step()
      c.io.refillValid.poke(false.B)
      c.io.refillVpn.poke(0.U)
      c.io.refillPpn.poke(0.U)

      lookup(refillVpn) shouldBe true

      c.io.flushValid.poke(true.B)
      c.io.flushVpn.poke(flushVpn.U)
      c.clock.step()
      c.io.flushValid.poke(false.B)
      c.io.flushVpn.poke(0.U)
      c.clock.step()

      withClue("sfence.vma should ignore address matching when bitmap check is enabled and CMODE=0") {
        lookup(refillVpn) shouldBe false
      }
    }
  }
}
EOF

rm -rf out

status=0

echo "HWE_BENCH_RESULTS_START"
if timeout 1200s mill -i -Djvm-xmx=8G -Djvm-xss=256m xiangshan.test.testOnly "$TEST_CLASS"; then
  echo "TEST: $TEST_NAME ... PASS"
else
  status=$?
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
