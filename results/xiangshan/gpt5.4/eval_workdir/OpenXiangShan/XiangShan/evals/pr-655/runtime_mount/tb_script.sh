#!/bin/bash
set -uo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export VERILATOR_ROOT=/tools/verilator-v4.210
export RISCV_HOME=/tools/riscv
export MILL_VERSION=0.7.4
export PATH="$JAVA_HOME/bin:/tools/mill/bin:$VERILATOR_ROOT/bin:$RISCV_HOME/bin:$PATH"

cat > /home/xiangshan/src/test/scala/cache/LoadPipeDataValidityTest.scala <<'EOF'
package cache

import chisel3._
import chisel3.util._
import chiseltest._
import freechips.rocketchip.tilelink.ClientStates
import org.scalatest.flatspec.AnyFlatSpec
import org.scalatest.matchers.must.Matchers
import xiangshan.cache._

class LoadPipeConflictHarness extends Module with HasDCacheParameters {
  val io = IO(new Bundle {
    val reqValid = Input(Bool())
    val dataReady = Input(Bool())
    val reqReady = Output(Bool())
    val dataReadValid = Output(Bool())
    val respValid = Output(Bool())
    val respMiss = Output(Bool())
    val respReplay = Output(Bool())
  })

  val dut = Module(new LoadPipe)
  val addr = "h80000000".U(PAddrBits.W)

  def zeroData(d: Data): Unit = d match {
    case v: Vec[_] =>
      v.foreach(x => zeroData(x.asInstanceOf[Data]))
    case r: Record =>
      r.elements.values.foreach(zeroData)
    case b: Bits =>
      b := 0.U(b.getWidth.W)
  }

  def onesData(d: Data): Unit = d match {
    case v: Vec[_] =>
      v.foreach(x => onesData(x.asInstanceOf[Data]))
    case r: Record =>
      r.elements.values.foreach(onesData)
    case b: Bits =>
      b := ((BigInt(1) << b.getWidth) - 1).U(b.getWidth.W)
  }

  dut.io.lsu.req.valid := io.reqValid
  dut.io.lsu.req.bits.cmd := MemoryOpConstants.M_XRD
  dut.io.lsu.req.bits.addr := addr
  dut.io.lsu.req.bits.data := 0.U
  dut.io.lsu.req.bits.mask := Fill(DataBytes, 1.U(1.W))
  dut.io.lsu.req.bits.id := 0.U
  dut.io.lsu.resp.ready := true.B
  dut.io.lsu.s1_paddr := addr
  dut.io.lsu.s1_kill := false.B

  dut.io.nack := false.B
  dut.io.meta_read.ready := true.B
  dut.io.data_read.ready := io.dataReady
  dut.io.miss_req.ready := true.B

  zeroData(dut.io.meta_resp)
  onesData(dut.io.data_resp)

  val metaVec = dut.io.meta_resp.asInstanceOf[Vec[Data]]
  metaVec(0) match {
    case r: Record =>
      val m = r.asInstanceOf[L1Metadata]
      m.tag := get_tag(addr)
      m.coh.state := ClientStates.Trunk
    case u: UInt =>
      val m = Wire(new L1Metadata)
      m.tag := get_tag(addr)
      m.coh.state := ClientStates.Trunk
      u := cacheParams.tagCode.encode(m.asUInt)
  }

  io.reqReady := dut.io.lsu.req.ready
  io.dataReadValid := dut.io.data_read.valid
  io.respValid := dut.io.lsu.resp.valid
  io.respMiss := dut.io.lsu.resp.bits.miss
  io.respReplay := dut.io.lsu.resp.bits.replay
}

class LoadPipeDataValidityTest extends AnyFlatSpec with ChiselScalatestTester with Matchers {
  top.Parameters.set(top.Parameters.simParameters)

  behavior of "LoadPipe"

  it should "replay when the data port is not ready after a hit request" in {
    test(new LoadPipeConflictHarness) { c =>
      c.io.reqValid.poke(true.B)
      c.io.dataReady.poke(true.B)
      c.clock.step()

      c.io.reqValid.poke(false.B)
      c.io.dataReady.poke(false.B)
      c.clock.step()

      c.io.respValid.expect(true.B)
      c.io.respMiss.expect(true.B)
      c.io.respReplay.expect(true.B)
    }
  }
}
EOF

echo "HWE_BENCH_RESULTS_START"

rc=0
timeout 1200s /tools/mill/bin/mill-0.7.4 -i XiangShan.test.testOnly -oDF -s cache.LoadPipeDataValidityTest || rc=$?

if [[ "$rc" -eq 0 ]]; then
  echo "TEST: loadpipe_data_port_conflict ... PASS"
else
  echo "TEST: loadpipe_data_port_conflict ... FAIL"
fi

echo "HWE_BENCH_RESULTS_END"
exit "$rc"
