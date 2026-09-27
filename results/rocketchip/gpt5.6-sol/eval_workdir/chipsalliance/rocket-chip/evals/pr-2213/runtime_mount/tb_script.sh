#!/bin/bash

set -uo pipefail

cd /home/rocket-chip || exit 1

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:$PATH"
export RISCV_HOME=/tools/riscv
export RISCV=/tools/riscv

probe_src=/home/rocket-chip/src/main/scala/amba/apb/HWEAPBFanoutBehaviorProbe.scala

cat > "$probe_src" <<'EOF'
package freechips.rocketchip.amba.apb

import Chisel._
import chisel3.testers.{BasicTester, TesterDriver}
import freechips.rocketchip.config.Parameters
import freechips.rocketchip.devices.debug.DebugModuleKey
import freechips.rocketchip.diplomacy._
import freechips.rocketchip.system.{DefaultConfig, ExampleRocketSystem, WithDebugAPB}

class HWEAPBProbeMaster()(implicit p: Parameters) extends LazyModule {
  val node = APBMasterNode(Seq(APBMasterPortParameters(Seq(APBMasterParameters("HWEAPBProbeMaster")))))

  lazy val module = new LazyModuleImp(this) {
    val (out, edge) = node.out(0)
    val io = IO(new Bundle {
      val psel    = Bool(INPUT)
      val penable = Bool(INPUT)
      val pwrite  = Bool(INPUT)
      val paddr   = UInt(INPUT, width = edge.bundle.addrBits)
      val pwdata  = UInt(INPUT, width = edge.bundle.dataBits)
      val pstrb   = UInt(INPUT, width = edge.bundle.dataBits/8)
      val pready  = Bool(OUTPUT)
      val pslverr = Bool(OUTPUT)
      val prdata  = UInt(OUTPUT, width = edge.bundle.dataBits)
    })

    out.psel    := io.psel
    out.penable := io.penable
    out.pwrite  := io.pwrite
    out.paddr   := io.paddr
    out.pprot   := APBParameters.PROT_DEFAULT
    out.pwdata  := io.pwdata
    out.pstrb   := io.pstrb
    out.pauser.foreach { _ := UInt(0) }

    io.pready  := out.pready
    io.pslverr := out.pslverr
    io.prdata  := out.prdata
  }
}

class HWEAPBProbeSlave(address: Seq[AddressSet], readData: BigInt)(implicit p: Parameters) extends LazyModule {
  val node = APBSlaveNode(Seq(APBSlavePortParameters(
    Seq(APBSlaveParameters(
      address = address,
      supportsWrite = true,
      supportsRead = true)),
    beatBytes = 4)))

  lazy val module = new LazyModuleImp(this) {
    val (in, edge) = node.in(0)
    val io = IO(new Bundle {
      val psel    = Bool(OUTPUT)
      val penable = Bool(OUTPUT)
    })

    io.psel    := in.psel
    io.penable := in.penable

    in.pready  := Bool(true)
    in.pslverr := Bool(false)
    in.prdata  := UInt(readData, width = edge.bundle.dataBits)
  }
}

class HWEAPBFanoutProbe(dmiTop: Int, apbRegBase: Int, includeGapResponder: Boolean)(implicit p: Parameters)
    extends LazyModule {
  val master = LazyModule(new HWEAPBProbeMaster())
  val fanout = LazyModule(new APBFanout)
  val dmiRegs = LazyModule(new HWEAPBProbeSlave(Seq(AddressSet(0, dmiTop - 1)), 0x11))
  val gapResponder = if (includeGapResponder) {
    Some(LazyModule(new HWEAPBProbeSlave(AddressSet.misaligned(dmiTop, apbRegBase - dmiTop), 0x33)))
  } else {
    None
  }
  val apbRegs = LazyModule(new HWEAPBProbeSlave(Seq(AddressSet(apbRegBase, 0xff)), 0x22))

  dmiRegs.node := fanout.node
  gapResponder.foreach { _.node := fanout.node }
  apbRegs.node := fanout.node
  fanout.node  := master.node

  lazy val module = new LazyModuleImp(this) {
    val io = IO(new Bundle {
      val psel     = Bool(INPUT)
      val penable  = Bool(INPUT)
      val paddr    = UInt(INPUT, width = master.module.io.paddr.getWidth)
      val dmiPsel  = Bool(OUTPUT)
      val dmiPen   = Bool(OUTPUT)
      val gapPsel  = Bool(OUTPUT)
      val gapPen   = Bool(OUTPUT)
      val apbPsel  = Bool(OUTPUT)
      val apbPen   = Bool(OUTPUT)
      val prdata   = UInt(OUTPUT, width = master.module.io.prdata.getWidth)
    })

    master.module.io.psel    := io.psel
    master.module.io.penable := io.penable
    master.module.io.pwrite  := Bool(false)
    master.module.io.paddr   := io.paddr
    master.module.io.pwdata  := UInt(0)
    master.module.io.pstrb   := UInt(0xf)

    io.dmiPsel := dmiRegs.module.io.psel
    io.dmiPen  := dmiRegs.module.io.penable
    io.gapPsel := gapResponder.map(_.module.io.psel).getOrElse(Bool(false))
    io.gapPen  := gapResponder.map(_.module.io.penable).getOrElse(Bool(false))
    io.apbPsel := apbRegs.module.io.psel
    io.apbPen  := apbRegs.module.io.penable
    io.prdata  := master.module.io.prdata
  }
}

class HWEAPBFanoutBehaviorTester(dmiTop: Int, apbRegBase: Int, includeGapResponder: Boolean)(implicit p: Parameters)
    extends BasicTester {
  val dut = Module(LazyModule(new HWEAPBFanoutProbe(dmiTop, apbRegBase, includeGapResponder)).module)
  val cycle = Reg(init = UInt(0, width = 4))
  cycle := cycle + UInt(1)

  val gapAddr = UInt(dmiTop, width = dut.io.paddr.getWidth)
  val dmiAddr = UInt(dmiTop - 4, width = dut.io.paddr.getWidth)
  val apbAddr = UInt(apbRegBase, width = dut.io.paddr.getWidth)

  dut.io.psel := cycle >= UInt(1) && cycle <= UInt(6)
  dut.io.penable := cycle === UInt(2) || cycle === UInt(4) || cycle === UInt(6)
  dut.io.paddr := Mux(cycle <= UInt(2), gapAddr, Mux(cycle <= UInt(4), dmiAddr, apbAddr))

  when (cycle === UInt(1) || cycle === UInt(2)) {
    assert(!dut.io.dmiPsel, "gap address selected the DMI-backed APB target")
    assert(!dut.io.apbPsel, "gap address selected the APB debug register target")
    assert(!dut.io.dmiPen, "gap access phase enabled the DMI-backed APB target")
    assert(!dut.io.apbPen, "gap access phase enabled the APB debug register target")
    if (includeGapResponder) {
      assert(dut.io.gapPsel, "explicit gap responder was not selected")
      when (cycle === UInt(2)) {
        assert(dut.io.gapPen, "explicit gap responder was not enabled in access phase")
      }
    } else {
      assert(!dut.io.gapPsel, "gap responder unexpectedly exists")
      assert(!dut.io.gapPen, "gap responder unexpectedly exists in access phase")
    }
  }

  when (cycle === UInt(3) || cycle === UInt(4)) {
    assert(dut.io.dmiPsel, "valid DMI-backed APB address did not select DMI target")
    assert(!dut.io.gapPsel, "valid DMI-backed APB address selected gap responder")
    assert(!dut.io.apbPsel, "valid DMI-backed APB address selected APB debug registers")
    assert(dut.io.prdata === UInt(0x11), "valid DMI-backed APB address returned wrong read data")
  }

  when (cycle === UInt(5) || cycle === UInt(6)) {
    assert(!dut.io.dmiPsel, "valid APB debug register address selected DMI target")
    assert(!dut.io.gapPsel, "valid APB debug register address selected gap responder")
    assert(dut.io.apbPsel, "valid APB debug register address did not select APB debug target")
    assert(dut.io.prdata === UInt(0x22), "valid APB debug register address returned wrong read data")
  }

  when (cycle === UInt(7)) { stop() }
}

object HWEAPBFanoutBehaviorProbe extends App {
  implicit val p: Parameters = new WithDebugAPB ++ new DefaultConfig

  val system = LazyModule(new ExampleRocketSystem)
  val debug = system.debugOpt.getOrElse {
    throw new RuntimeException("debug module was not instantiated")
  }
  val apbNode = debug.apbNodeOpt.getOrElse {
    throw new RuntimeException("APB debug interface was not instantiated")
  }

  val cfg = p(DebugModuleKey).get
  val dmiTop = (1 << cfg.nDMIAddrSize) << 2
  val apbPorts = apbNode.edges.out.map(_.slave.slaves.flatMap(_.address))
  if (apbPorts.size < 2) {
    throw new RuntimeException(s"expected APB fanout to have at least 2 outputs, got ${apbPorts.size}")
  }

  val apbRegBase = apbPorts.flatten.map(_.base).max.toInt
  if (dmiTop >= apbRegBase) {
    throw new RuntimeException(
      s"expected a debug APB gap, got dmiTop=0x${dmiTop.toHexString}, apbRegBase=0x${apbRegBase.toHexString}")
  }

  def owners(addr: Int): Seq[Int] =
    apbPorts.zipWithIndex.collect { case (sets, idx) if sets.exists(_.contains(BigInt(addr))) => idx }

  val gapAddrs = dmiTop until apbRegBase by 4
  val includeGapResponder = gapAddrs.nonEmpty && gapAddrs.forall(addr => owners(addr).nonEmpty)

  println(
    s"debug APB behavioral probe: dmiTop=0x${dmiTop.toHexString}, apbRegBase=0x${apbRegBase.toHexString}, explicitGapResponder=$includeGapResponder")

  val ok = TesterDriver.execute(() => new HWEAPBFanoutBehaviorTester(dmiTop, apbRegBase, includeGapResponder))
  if (!ok) {
    throw new RuntimeException("APBFanout boundary behavior does not protect the debug APB gap")
  }
}
EOF

echo "HWE_BENCH_RESULTS_START"
timeout 1200s sbt -no-colors "runMain freechips.rocketchip.amba.apb.HWEAPBFanoutBehaviorProbe"
status=$?

if [ "$status" -eq 0 ]; then
  echo "TEST: debug_apb_gap_behavior ... PASS"
else
  echo "TEST: debug_apb_gap_behavior ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$status"
