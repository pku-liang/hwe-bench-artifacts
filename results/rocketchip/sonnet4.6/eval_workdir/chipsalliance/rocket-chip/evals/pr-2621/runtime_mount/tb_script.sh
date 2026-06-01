#!/bin/bash
set -uo pipefail

cd /home/rocket-chip

export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
export VERILATOR_ROOT=/tools/verilator
export RISCV=/tools/riscv
export RISCV_HOME=/tools/riscv
export SBT_OPTS="${SBT_OPTS:+$SBT_OPTS }-Dsbt.log.noformat=true"

mkdir -p src/main/scala/freechips/rocketchip/repro
cat > src/main/scala/freechips/rocketchip/repro/TLBCompatMain.scala <<'EOF'
package freechips.rocketchip.repro

import Chisel._
import chisel3.testers.{BasicTester, TesterDriver}
import freechips.rocketchip.config.Parameters
import freechips.rocketchip.diplomacy.{AddressSet, LazyModule, LazyModuleImp, ValName}
import freechips.rocketchip.diplomaticobjectmodel.model.{OMDCache, OMICache}
import freechips.rocketchip.rocket._
import freechips.rocketchip.system.DefaultConfig
import freechips.rocketchip.tile.{RocketTileParams, TileKey}
import freechips.rocketchip.tile.{TileVisibilityNodeKey}
import freechips.rocketchip.tilelink.{ReadPattern, TLEdgeOut, TLEphemeralNode, TLRAM, TLPatternPusher}

class TLBBehaviorProbe(cfg: TLBConfig)(implicit p: Parameters) extends LazyModule {
  val pusher = LazyModule(new TLPatternPusher("tlb-behavior-probe", Seq(ReadPattern(0, 0))))
  val visibility = TLEphemeralNode()(ValName("tile_master"))
  val ram = LazyModule(new TLRAM(AddressSet(0x0, 0xffffL), beatBytes = 64))

  ram.node := visibility := pusher.node

  lazy val module = new LazyModuleImp(this) {
    val io = IO(new Bundle {
      val finished = Bool(OUTPUT)
    })
    pusher.module.io.run := Bool(false)
    val ramModule = ram.module

    implicit val edge: TLEdgeOut = visibility.edges.out.head
    implicit val localP: Parameters = p.alterMap(Map(
      TileKey -> RocketTileParams(),
      TileVisibilityNodeKey -> visibility))
    val tlb = Module(new TLB(false, 3, cfg))

    val phase = Reg(init = UInt(0, 4))
    val reqVAddr = Wire(UInt(width = tlb.io.req.bits.vaddr.getWidth))
    val refillVPN = Wire(UInt(width = tlb.io.ptw.resp.bits.pte.ppn.getWidth))
    val ptbr = Wire(new PTBR)
    val status = Wire(new MStatus)
    val resp = Wire(new PTWResp)

    reqVAddr := UInt(0)
    refillVPN := UInt(0)

    ptbr := UInt(0).asTypeOf(new PTBR)
    ptbr.mode := UInt(8)

    status := UInt(0).asTypeOf(new MStatus)
    status.prv := UInt(PRV.S)
    status.dprv := UInt(PRV.S)

    resp := UInt(0).asTypeOf(new PTWResp)
    resp.pte.v := Bool(true)
    resp.pte.r := Bool(true)
    resp.pte.w := Bool(true)
    resp.pte.d := Bool(true)
    resp.pte.a := Bool(true)
    resp.pte.g := Bool(true)
    resp.pte.ppn := refillVPN
    resp.level := UInt(localP(PgLevels) - 1)
    resp.homogeneous := Bool(true)

    tlb.io.req.valid := Bool(false)
    tlb.io.req.bits.vaddr := reqVAddr
    tlb.io.req.bits.passthrough := Bool(false)
    tlb.io.req.bits.size := UInt(0)
    tlb.io.req.bits.cmd := M_XRD
    tlb.io.sfence.valid := Bool(false)
    tlb.io.sfence.bits.rs1 := Bool(false)
    tlb.io.sfence.bits.rs2 := Bool(false)
    tlb.io.sfence.bits.addr := UInt(0)
    tlb.io.sfence.bits.asid := UInt(0)
    tlb.io.ptw.req.ready := Bool(true)
    tlb.io.ptw.resp.valid := Bool(false)
    tlb.io.ptw.resp.bits := resp
    tlb.io.ptw.ptbr := ptbr
    tlb.io.ptw.status := status
    tlb.io.ptw.pmp.foreach(_ := UInt(0).asTypeOf(new PMP))
    tlb.io.ptw.customCSRs.csrs.foreach(_ := UInt(0).asTypeOf(new freechips.rocketchip.tile.CustomCSRIO))
    tlb.io.kill := Bool(false)

    def issue(vpn: Int): Unit = {
      reqVAddr := UInt(BigInt(vpn) << 12)
      tlb.io.req.valid := Bool(true)
    }

    def refill(vpn: Int): Unit = {
      refillVPN := UInt(vpn)
      tlb.io.ptw.resp.valid := Bool(true)
    }

    switch (phase) {
      is (UInt(0)) { issue(0);  when (tlb.io.req.ready) { phase := UInt(1) } }
      is (UInt(1)) { when (tlb.io.ptw.req.fire()) { phase := UInt(2) } }
      is (UInt(2)) { refill(0); phase := UInt(3) }
      is (UInt(3)) { issue(8);  when (tlb.io.req.ready) { phase := UInt(4) } }
      is (UInt(4)) { when (tlb.io.ptw.req.fire()) { phase := UInt(5) } }
      is (UInt(5)) { refill(8); phase := UInt(6) }
      is (UInt(6)) { issue(16); when (tlb.io.req.ready) { phase := UInt(7) } }
      is (UInt(7)) { when (tlb.io.ptw.req.fire()) { phase := UInt(8) } }
      is (UInt(8)) { refill(16); phase := UInt(9) }
      is (UInt(9)) {
        issue(0)
        when (tlb.io.req.ready) {
          phase := Mux(tlb.io.resp.miss, UInt(11), UInt(10))
        }
      }
      is (UInt(10)) {
        issue(8)
        when (tlb.io.req.ready) {
          assert(tlb.io.resp.miss, "TLB retained too many same-set base-page translations")
          phase := UInt(11)
        }
      }
    }

    io.finished := phase === UInt(11)
  }
}

class TLBBehaviorTester(cfg: TLBConfig)(implicit p: Parameters) extends BasicTester {
  val dut = Module(LazyModule(new TLBBehaviorProbe(cfg)).module)
  when (dut.io.finished) {
    stop()
  }
}

object TLBCompatMain extends App {
  val cfg = TLBConfig(nSets = 2, nWays = 8, nSectors = 4, nSuperpageEntries = 2)
  val expectedEntries = cfg.nSets * cfg.nWays

  require(cfg.nWays == 8)

  val icache = OMICache(
    memoryRegions = Nil,
    interrupts = Nil,
    nSets = 64,
    nWays = 4,
    blockSizeBytes = 64,
    dataMemorySizeBytes = 64 * 4 * 64,
    dataECC = None,
    tagECC = None,
    nTLBEntries = expectedEntries,
    nTLBSets = cfg.nSets,
    nTLBWays = cfg.nWays,
    maxTimSize = 0,
    memories = Nil)

  val dcache = OMDCache(
    memoryRegions = Nil,
    interrupts = Nil,
    nSets = 64,
    nWays = 4,
    blockSizeBytes = 64,
    dataMemorySizeBytes = 64 * 4 * 64,
    dataECC = None,
    tagECC = None,
    nTLBEntries = expectedEntries,
    nTLBSets = cfg.nSets,
    nTLBWays = cfg.nWays,
    memories = Nil)

  require(icache.nTLBEntries == expectedEntries)
  require(dcache.nTLBEntries == expectedEntries)

  implicit val p: Parameters = (new DefaultConfig).toInstance
  require(TesterDriver.execute(() => new TLBBehaviorTester(cfg)), "TLB behavior tester failed")
}
EOF

log_file=/home/rocket-chip/tlb_compat_run.log
test_name=tlb-compat-api-and-shape
status=0

if sbt "runMain freechips.rocketchip.repro.TLBCompatMain" 2>&1 | tee "$log_file"; then
  result=PASS
else
  status=${PIPESTATUS[0]}
  result=FAIL
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: ${test_name} ... ${result}"
echo "HWE_BENCH_RESULTS_END"

exit "$status"
