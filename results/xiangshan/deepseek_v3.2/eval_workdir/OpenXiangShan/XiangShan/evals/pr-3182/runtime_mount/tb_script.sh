#!/bin/bash
set -uo pipefail

cd /home/xiangshan || exit 2

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
export MILL_VERSION="$(cat .mill-version)"

mkdir -p src/test/scala/xiangshan/frontend

cat > src/test/scala/xiangshan/frontend/IFUMmioGpfTest.scala <<'EOF'
package xiangshan.frontend

import chisel3._
import chisel3.util.log2Ceil
import chiseltest._
import chiseltest.ChiselScalatestTester
import chiseltest.VerilatorBackendAnnotation
import chiseltest.simulator.VerilatorFlags
import org.chipsalliance.cde.config.Parameters
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.should.Matchers
import top.DefaultConfig
import utility.Constantin
import xiangshan._
import xiangshan.backend.fu.PMPRespBundle
import xiangshan.cache.mmu.TlbResp
import xiangshan.frontend.icache.{HasICacheParameters, ICacheMainPipeResp, ICachePerfInfo, InsUncacheResp}

class IFUMmioGpfHarness(implicit val p: Parameters) extends Module with HasICacheParameters {
  val io = IO(new Bundle {
    val ftqReqValid = Input(Bool())
    val ftqReqReady = Output(Bool())
    val startAddr = Input(UInt(VAddrBits.W))
    val nextlineStart = Input(UInt(VAddrBits.W))
    val nextStartAddr = Input(UInt(VAddrBits.W))

    val icacheRespValid = Input(Bool())
    val icacheRespPAddr = Input(UInt(PAddrBits.W))
    val icacheRespGPAddr = Input(UInt(GPAddrBits.W))
    val icacheRespData = Input(UInt(blockBits.W))

    val uncacheRespValid = Input(Bool())
    val uncacheRespData = Input(UInt(32.W))

    val tlbRespGPF = Input(Bool())
    val tlbRespPAddr = Input(UInt(PAddrBits.W))
    val tlbRespGPAddr = Input(UInt(GPAddrBits.W))

    val uncacheReqValid = Output(Bool())
    val tlbReqValid = Output(Bool())
    val toIbufferValid = Output(Bool())
    val exceptionType0 = Output(UInt(ExceptionType.width.W))
    val gpaddrMemWen = Output(Bool())
    val gpaddrMemWaddr = Output(UInt(log2Ceil(FtqSize).W))
    val gpaddrMemWdata = Output(UInt(GPAddrBits.W))
  })

  val dut = Module(new NewIFU)

  // Keep standalone chiseltest builds compatible with utility.LogPerfHelper.
  val timer = WireInit(0.U(64.W))
  val logEnable = WireInit(false.B)
  val clean = WireInit(false.B)
  val dump = WireInit(false.B)
  dontTouch(timer)
  dontTouch(logEnable)
  dontTouch(clean)
  dontTouch(dump)

  val ftqReq = WireInit(0.U.asTypeOf(new FetchRequestBundle))
  ftqReq.startAddr := io.startAddr
  ftqReq.nextlineStart := io.nextlineStart
  ftqReq.nextStartAddr := io.nextStartAddr
  ftqReq.ftqIdx := 0.U.asTypeOf(new FtqPtr)
  ftqReq.ftqOffset.valid := false.B
  ftqReq.ftqOffset.bits := 0.U
  ftqReq.topdown_info := 0.U.asTypeOf(new FrontendTopDownBundle)

  dut.io.ftqInter.fromFtq.req.valid := io.ftqReqValid
  dut.io.ftqInter.fromFtq.req.bits := ftqReq
  dut.io.ftqInter.fromFtq.redirect.valid := false.B
  dut.io.ftqInter.fromFtq.redirect.bits := 0.U.asTypeOf(dut.io.ftqInter.fromFtq.redirect.bits)
  dut.io.ftqInter.fromFtq.topdown_redirect.valid := false.B
  dut.io.ftqInter.fromFtq.topdown_redirect.bits := 0.U.asTypeOf(dut.io.ftqInter.fromFtq.topdown_redirect.bits)
  dut.io.ftqInter.fromFtq.flushFromBpu.s2.valid := false.B
  dut.io.ftqInter.fromFtq.flushFromBpu.s2.bits := 0.U.asTypeOf(new FtqPtr)
  dut.io.ftqInter.fromFtq.flushFromBpu.s3.valid := false.B
  dut.io.ftqInter.fromFtq.flushFromBpu.s3.bits := 0.U.asTypeOf(new FtqPtr)
  io.ftqReqReady := dut.io.ftqInter.fromFtq.req.ready

  val icacheResp0 = WireInit(0.U.asTypeOf(new ICacheMainPipeResp))
  icacheResp0.vaddr := io.startAddr
  icacheResp0.data := io.icacheRespData
  icacheResp0.paddr := io.icacheRespPAddr
  icacheResp0.gpaddr := io.icacheRespGPAddr
  icacheResp0.tlbExcp.pageFault := false.B
  icacheResp0.tlbExcp.guestPageFault := false.B
  icacheResp0.tlbExcp.accessFault := false.B
  icacheResp0.tlbExcp.mmio := true.B

  dut.io.icacheInter.icacheReady := true.B
  dut.io.icacheInter.resp(0).valid := io.icacheRespValid
  dut.io.icacheInter.resp(0).bits := icacheResp0
  for (i <- 1 until PortNumber) {
    dut.io.icacheInter.resp(i).valid := false.B
    dut.io.icacheInter.resp(i).bits := 0.U.asTypeOf(new ICacheMainPipeResp)
  }
  dut.io.icacheInter.topdownIcacheMiss := false.B
  dut.io.icacheInter.topdownItlbMiss := false.B
  dut.io.icachePerfInfo := 0.U.asTypeOf(new ICachePerfInfo)

  dut.io.toIbuffer.ready := true.B
  dut.io.uncacheInter.toUncache.ready := true.B

  val uncacheResp = WireInit(0.U.asTypeOf(new InsUncacheResp))
  uncacheResp.data := io.uncacheRespData
  dut.io.uncacheInter.fromUncache.valid := io.uncacheRespValid
  dut.io.uncacheInter.fromUncache.bits := uncacheResp

  val tlbResp = WireInit(0.U.asTypeOf(new TlbResp))
  tlbResp.miss := false.B
  tlbResp.paddr(0) := io.tlbRespPAddr
  tlbResp.gpaddr(0) := io.tlbRespGPAddr
  tlbResp.excp(0).gpf.instr := io.tlbRespGPF
  tlbResp.excp(0).pf.instr := false.B
  tlbResp.excp(0).af.instr := false.B
  dut.io.iTLBInter.req.ready := true.B
  dut.io.iTLBInter.resp.valid := true.B
  dut.io.iTLBInter.resp.bits := tlbResp

  val pmpResp = WireInit(0.U.asTypeOf(new PMPRespBundle))
  pmpResp.mmio := true.B
  pmpResp.instr := false.B
  dut.io.pmp.resp := pmpResp

  dut.io.mmioCommitRead.mmioLastCommit := false.B
  dut.io.frontendTrigger := 0.U.asTypeOf(new FrontendTdataDistributeIO)
  for (i <- 0 until CommitWidth) {
    dut.io.rob_commits(i).valid := false.B
    dut.io.rob_commits(i).bits := 0.U.asTypeOf(new RobCommitInfo)
  }

  io.uncacheReqValid := dut.io.uncacheInter.toUncache.valid
  io.tlbReqValid := dut.io.iTLBInter.req.valid
  io.toIbufferValid := dut.io.toIbuffer.valid
  io.exceptionType0 := dut.io.toIbuffer.bits.exceptionType(0)
  io.gpaddrMemWen := dut.io.toBackend.gpaddrMem_wen
  io.gpaddrMemWaddr := dut.io.toBackend.gpaddrMem_waddr
  io.gpaddrMemWdata := dut.io.toBackend.gpaddrMem_wdata
}

class IFUMmioGpfTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  val defaultConfig = new DefaultConfig
  implicit val config: Parameters = defaultConfig
    .alterPartial {
      case XSCoreParamsKey => defaultConfig(XSTileKey).head
    }
    .alter((site, here, up) => {
      case DebugOptionsKey => up(DebugOptionsKey).copy(EnablePerfDebug = false)
    })

  behavior of "NewIFU MMIO resend guest page fault"

  it should "forward the resend guest page fault and guest physical address" in {
    val startAddr = BigInt(0x0)
    val nextlineStart = BigInt(0x40)
    val nextStartAddr = BigInt(0x4)
    val icachePAddr = BigInt(0x6)
    val icacheGPAddr = BigInt(0x111)
    val tlbPAddr = BigInt(0x2006)
    val tlbGPAddr = BigInt(0x345)
    val uncacheInstr = BigInt("00000013", 16)

    Constantin.init(false)

    test(new IFUMmioGpfHarness()(config)).withAnnotations(
      Seq(
        VerilatorBackendAnnotation,
        VerilatorFlags(Seq("-DSIM_TOP_MODULE_NAME=IFUMmioGpfHarness"))
      )
    ) { dut =>
      dut.io.ftqReqValid.poke(false.B)
      dut.io.startAddr.poke(startAddr.U)
      dut.io.nextlineStart.poke(nextlineStart.U)
      dut.io.nextStartAddr.poke(nextStartAddr.U)
      dut.io.icacheRespValid.poke(true.B)
      dut.io.icacheRespPAddr.poke(icachePAddr.U)
      dut.io.icacheRespGPAddr.poke(icacheGPAddr.U)
      dut.io.icacheRespData.poke(0.U)
      dut.io.uncacheRespValid.poke(false.B)
      dut.io.uncacheRespData.poke(uncacheInstr.U(32.W))
      dut.io.tlbRespGPF.poke(true.B)
      dut.io.tlbRespPAddr.poke(tlbPAddr.U)
      dut.io.tlbRespGPAddr.poke(tlbGPAddr.U)

      dut.clock.step(2)
      dut.io.ftqReqReady.expect(true.B)

      dut.io.ftqReqValid.poke(true.B)
      dut.clock.step()
      dut.io.ftqReqValid.poke(false.B)

      var sawUncacheReq = false
      var cycles = 0
      while (!sawUncacheReq && cycles < 20) {
        sawUncacheReq = dut.io.uncacheReqValid.peek().litToBoolean
        if (!sawUncacheReq) {
          dut.clock.step()
          cycles += 1
        }
      }
      assert(sawUncacheReq, "Timed out waiting for the MMIO uncache request")

      dut.io.uncacheRespValid.poke(true.B)
      dut.clock.step(2)
      dut.io.uncacheRespValid.poke(false.B)

      cycles = 0
      while (!dut.io.tlbReqValid.peek().litToBoolean && cycles < 20) {
        dut.clock.step()
        cycles += 1
      }
      assert(dut.io.tlbReqValid.peek().litToBoolean, "Timed out waiting for the MMIO TLB resend request")

      cycles = 0
      while (!dut.io.toIbufferValid.peek().litToBoolean && cycles < 20) {
        dut.clock.step()
        cycles += 1
      }
      assert(dut.io.toIbufferValid.peek().litToBoolean, "Timed out waiting for the MMIO ibuffer output")

      dut.io.exceptionType0.expect(ExceptionType.igpf)
      dut.io.gpaddrMemWen.expect(true.B)
      dut.io.gpaddrMemWaddr.expect(0.U)
      dut.io.gpaddrMemWdata.expect(tlbGPAddr.U(dut.io.gpaddrMemWdata.getWidth.W))
    }
  }
}
EOF

status=0
test_name="ifu-mmio-gpf-resend"

echo "HWE_BENCH_RESULTS_START"
if mill -i xiangshan[chisel].test.testOnly xiangshan.frontend.IFUMmioGpfTest; then
  echo "TEST: ${test_name} ... PASS"
else
  status=$?
  echo "TEST: ${test_name} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${status}"
