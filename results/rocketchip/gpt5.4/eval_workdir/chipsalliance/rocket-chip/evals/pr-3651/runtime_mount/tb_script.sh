#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

if [[ -f /etc/rocket_chip_bash_env ]]; then
  # shellcheck disable=SC1091
  source /etc/rocket_chip_bash_env
fi

TBGEN_DIR=/home/rocket-chip/.tbgen
MILL_BIN="$TBGEN_DIR/mill-0.11.13"
FIRTOOL_DIR="$TBGEN_DIR/firtool"
FIRTOOL_BIN="$FIRTOOL_DIR/bin/firtool"
VERILATOR_COMPAT_ROOT="$TBGEN_DIR/verilator-root"
BUILD_MARKER="// TBGEN PTW repro"

ensure_mill() {
  if [[ ! -x "$MILL_BIN" ]]; then
    mkdir -p "$TBGEN_DIR"
    curl -L https://github.com/com-lihaoyi/mill/releases/download/0.11.13/0.11.13 -o "$MILL_BIN"
    chmod +x "$MILL_BIN"
  fi
}

ensure_firtool() {
  if [[ ! -x "$FIRTOOL_BIN" ]]; then
    mkdir -p "$FIRTOOL_DIR"
    curl -L https://github.com/llvm/circt/releases/download/firtool-1.37.0/firrtl-bin-ubuntu-20.04.tar.gz -o "$FIRTOOL_DIR/firtool.tgz"
    tar -xzf "$FIRTOOL_DIR/firtool.tgz" -C "$FIRTOOL_DIR" --strip-components=1
  fi
}

ensure_verilator_root() {
  if [[ ! -e "$VERILATOR_COMPAT_ROOT/verilator_bin" ]]; then
    rm -rf "$VERILATOR_COMPAT_ROOT"
    mkdir -p "$VERILATOR_COMPAT_ROOT/bin"
    ln -s /tools/verilator/bin/verilator_bin "$VERILATOR_COMPAT_ROOT/verilator_bin"
    ln -s /tools/verilator/share/verilator/bin/verilator_includer "$VERILATOR_COMPAT_ROOT/bin/verilator_includer"
    ln -s /tools/verilator/share/verilator/include "$VERILATOR_COMPAT_ROOT/include"
  fi
}

ensure_build_module() {
  if ! grep -qF "$BUILD_MARKER" build.sc; then
    cat >> build.sc <<'EOF'

// TBGEN PTW repro
object ptwRepro extends ScalaModule {
  def scalaVersion = T(v.scala)
  override def millSourcePath = os.pwd / "tbgen-ptw-repro"
  override def moduleDeps = super.moduleDeps ++ Seq(rocketchip("5.1.0"))
  override def ivyDeps = super.ivyDeps() ++ Agg(
    v.chiselCrossVersions("5.1.0")._1
  )
  override def scalacPluginIvyDeps = T(
    super.scalacPluginIvyDeps() ++ Agg(v.chiselCrossVersions("5.1.0")._2)
  )
}
EOF
  fi
}

write_repro_source() {
  mkdir -p tbgen-ptw-repro/src/ptwrepro
  cat > tbgen-ptw-repro/src/ptwrepro/PTWGuestFaultRepro.scala <<'EOF'
package ptwrepro

import chisel3._
import chisel3.util._
import chisel3.simulator.EphemeralSimulator._

import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._

import freechips.rocketchip.diplomacy.{AddressSet, IdRange, RegionType, TransferSizes}
import freechips.rocketchip.rocket._
import freechips.rocketchip.subsystem.BaseSubsystemConfig
import freechips.rocketchip.tile.{BuildRoCC, RocketTileParams, TileKey, TileVisibilityNodeKey}
import freechips.rocketchip.tilelink._

class DummyTLManager(address: AddressSet)(implicit p: Parameters) extends LazyModule {
  val node = TLManagerNode(Seq(TLSlavePortParameters.v1(
    Seq(TLSlaveParameters.v1(
      address = List(address),
      resources = Nil,
      regionType = RegionType.IDEMPOTENT,
      executable = true,
      supportsGet = TransferSizes(1, 8),
      supportsPutPartial = TransferSizes.none,
      supportsPutFull = TransferSizes.none,
      fifoId = Some(0)
    )),
    beatBytes = 8,
    minLatency = 1
  )))

  lazy val module = new LazyModuleImp(this) {}
}

class PTWGuestFaultDUT(implicit p: Parameters) extends LazyModule {
  private val tileParams = RocketTileParams(
    core = RocketCoreParams(
      useHypervisor = true,
      nPMPs = 0,
      nL2TLBEntries = 0,
      nPTECacheEntries = 0,
      fpu = None,
      clockGate = false
    ),
    btb = None
  )

  val visibilityNode = TLEphemeralNode()
  val client = TLClientNode(Seq(TLMasterPortParameters.v1(Seq(TLMasterParameters.v1(name = "dummy", sourceId = IdRange(0, 1))))))
  val manager = LazyModule(new DummyTLManager(AddressSet(0x0, (BigInt(1) << 40) - 1)))
  manager.node := visibilityNode
  visibilityNode := client

  val ptwP: Parameters = p.alterMap(Map(
    TileKey -> tileParams,
    TileVisibilityNodeKey -> visibilityNode,
    BuildRoCC -> Nil
  ))

  override lazy val module = new PTWGuestFaultDUTModule(this)
}

class PTWGuestFaultDUTModule(outer: PTWGuestFaultDUT) extends LazyModuleImp(outer) {
  override implicit val p: Parameters = outer.ptwP

  val io = IO(new Bundle {
    val done = Output(Bool())
  })

  val ptw = Module(new PTW(1)(outer.visibilityNode.edges.out.head, outer.ptwP))
  ptw.io.requestor(0) := DontCare
  ptw.io.mem := DontCare
  ptw.io.dpath := DontCare

  def tablePte(ppn: BigInt): UInt = ((ppn << 10) | 0x1).U(64.W)

  def leafPte(ppn: BigInt, user: Boolean): UInt = {
    val lowBits = if (user) 0x53 else 0x43
    ((ppn << 10) | lowBits).U(64.W)
  }

  val stage2RootLeaf = leafPte(ppn = BigInt(1) << 18, user = true)
  val stage1Level0Table = tablePte(ppn = 0x234)
  val stage2MidLeaf0 = leafPte(ppn = BigInt(2) << 18, user = true)
  val stage1Level1Table = tablePte(ppn = 0x345)
  val stage2MidLeaf1 = leafPte(ppn = BigInt(3) << 18, user = true)
  val stage1Level2BadTable = tablePte(ppn = BigInt(1) << 30)
  val responseData = VecInit(Seq(
    stage2RootLeaf,
    stage1Level0Table,
    stage2MidLeaf0,
    stage1Level1Table,
    stage2MidLeaf1,
    stage1Level2BadTable
  ))

  val requestPending = RegInit(true.B)
  when (ptw.io.requestor(0).req.fire) {
    requestPending := false.B
  }

  ptw.io.requestor(0).req.valid := requestPending
  ptw.io.requestor(0).req.bits.valid := requestPending
  ptw.io.requestor(0).req.bits.bits.addr := 0.U
  ptw.io.requestor(0).req.bits.bits.need_gpa := false.B
  ptw.io.requestor(0).req.bits.bits.vstage1 := true.B
  ptw.io.requestor(0).req.bits.bits.stage2 := true.B

  val ptbr = 0.U.asTypeOf(new PTBR)
  ptbr.mode := 0.U
  ptbr.asid := 0.U
  ptbr.ppn := 0.U

  val vsatp = 0.U.asTypeOf(new PTBR)
  vsatp.mode := vsatp.pgLevelsToMode(3).U
  vsatp.asid := 0.U
  vsatp.ppn := 0x80.U

  val hgatp = 0.U.asTypeOf(new PTBR)
  hgatp.mode := hgatp.pgLevelsToMode(3).U
  hgatp.asid := 0.U
  hgatp.ppn := 0.U

  ptw.io.dpath.ptbr := ptbr
  ptw.io.dpath.vsatp := vsatp
  ptw.io.dpath.hgatp := hgatp
  ptw.io.dpath.sfence.valid := false.B
  ptw.io.dpath.sfence.bits := 0.U.asTypeOf(new SFenceReq)
  ptw.io.dpath.status := 0.U.asTypeOf(new MStatus)
  ptw.io.dpath.hstatus := 0.U.asTypeOf(new HStatus)
  ptw.io.dpath.gstatus := 0.U.asTypeOf(new MStatus)
  ptw.io.dpath.pmp := 0.U.asTypeOf(ptw.io.dpath.pmp)
  ptw.io.dpath.customCSRs := DontCare

  val reqCount = RegInit(0.U(3.W))
  val respDelay1Valid = RegInit(false.B)
  val respDelay2Valid = RegInit(false.B)
  val respDelay1Data = Reg(UInt(64.W))
  val respDelay2Data = Reg(UInt(64.W))

  when (ptw.io.mem.req.fire) {
    assert(reqCount < responseData.length.U, "PTW issued more memory requests than expected")
    respDelay1Valid := true.B
    respDelay1Data := responseData(reqCount)
    reqCount := reqCount + 1.U
  }.otherwise {
    respDelay1Valid := false.B
  }
  respDelay2Valid := respDelay1Valid
  respDelay2Data := respDelay1Data

  ptw.io.mem.req.ready := true.B
  ptw.io.mem.s2_nack := false.B
  ptw.io.mem.s2_nack_cause_raw := false.B
  ptw.io.mem.s2_uncached := false.B
  ptw.io.mem.s2_paddr := 0.U
  ptw.io.mem.resp.valid := respDelay2Valid
  ptw.io.mem.resp.bits := 0.U.asTypeOf(new HellaCacheResp)
  ptw.io.mem.resp.bits.data := respDelay2Data
  ptw.io.mem.replay_next := false.B
  ptw.io.mem.s2_xcpt := 0.U.asTypeOf(new HellaCacheExceptions)
  ptw.io.mem.s2_gpa := 0.U
  ptw.io.mem.s2_gpa_is_pte := false.B
  ptw.io.mem.ordered := true.B
  ptw.io.mem.store_pending := false.B
  ptw.io.mem.perf := 0.U.asTypeOf(new HellaCachePerfEvents)
  ptw.io.mem.clock_enabled := true.B

  val done = RegInit(false.B)
  when (ptw.io.requestor(0).resp.valid) {
    printf(p"PTW resp reqCount=${reqCount} gf=${ptw.io.requestor(0).resp.bits.gf} ae_final=${ptw.io.requestor(0).resp.bits.ae_final} gpa_is_pte=${ptw.io.requestor(0).resp.bits.gpa_is_pte}\n")
    assert(reqCount === 6.U, "PTW responded after an unexpected number of memory requests")
    assert(ptw.io.requestor(0).resp.bits.pte.table(), "Final PTW response should contain a valid table PTE")
    assert(ptw.io.requestor(0).resp.bits.gpa_is_pte, "Final PTW response should still be marked as a GPA PTE")
    assert(!ptw.io.requestor(0).resp.bits.gf, "PTW incorrectly raised guest fault on a valid table PTE")
    assert(!ptw.io.requestor(0).resp.bits.ae_final, "PTW incorrectly raised ae_final on a valid table PTE")
    done := true.B
  }

  io.done := done
}

object PTWGuestFaultRepro extends App {
  implicit val p: Parameters = new BaseSubsystemConfig
  simulate(LazyModule(new PTWGuestFaultDUT).module) { dut =>
    dut.reset.poke(true.B)
    dut.clock.step(2)
    dut.reset.poke(false.B)
    dut.clock.stepUntil(dut.io.done, 1, 80)
    dut.io.done.expect(true.B, "timed out waiting for PTW response")
  }
}
EOF
}

run_reproducer() {
  export PATH="$FIRTOOL_DIR/bin:$PATH"
  export VERILATOR_ROOT="$VERILATOR_COMPAT_ROOT"
  "$MILL_BIN" -i ptwRepro.runMain ptwrepro.PTWGuestFaultRepro
}

ensure_mill
ensure_firtool
ensure_verilator_root
ensure_build_module
write_repro_source

echo "HWE_BENCH_RESULTS_START"
if run_reproducer; then
  echo "TEST: ptw_guest_fault_table_entry ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  echo "TEST: ptw_guest_fault_table_entry ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi
