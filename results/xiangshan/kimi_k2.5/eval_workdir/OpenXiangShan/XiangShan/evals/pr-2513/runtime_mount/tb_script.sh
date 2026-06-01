#!/bin/bash
set -uo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export RISCV_HOME=/tools/riscv
: "${JAVA_HOME:=/usr/lib/jvm/java-11-openjdk-amd64}"
export JAVA_HOME
if [ -f .mill-version ]; then
  export MILL_VERSION
  MILL_VERSION="$(cat .mill-version)"
fi

verilator_share_root=/tools/v4.210/share/verilator
if [ ! -x "$verilator_share_root/bin/verilator_includer" ]; then
  verilator_share_root=/tools/verilator
fi

mkdir -p .verilator-root/bin src/test/scala/pr2513
for f in verilator verilator_bin verilator_bin_dbg verilator_coverage verilator_coverage_bin_dbg verilator_gantt verilator_profcfunc; do
  ln -sf "/tools/verilator/bin/$f" ".verilator-root/bin/$f"
done
ln -sf "$verilator_share_root/bin/verilator_includer" .verilator-root/bin/verilator_includer
ln -sfn "$verilator_share_root/include" .verilator-root/include
export VERILATOR_ROOT=/home/xiangshan/.verilator-root
export PATH="$VERILATOR_ROOT/bin:/tools/verilator/bin:$PATH"

cat > src/test/scala/pr2513/FusionDecoderSameSrcSpec.scala <<'EOF'
package pr2513

import chisel3._
import chiseltest._
import chiseltest.simulator.TreadleBackendAnnotation
import org.chipsalliance.cde.config.Parameters
import xiangshan.XSTester
import xiangshan.backend.Bundles.DecodedInst
import xiangshan.backend.decode.FusionDecoder

class FusionDecoderHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val valid0 = Input(Bool())
    val inst0 = Input(UInt(32.W))
    val valid1 = Input(Bool())
    val inst1 = Input(UInt(32.W))
    val outValid = Output(Bool())
    val lsrc2Valid = Output(Bool())
    val lsrc2 = Output(UInt(6.W))
    val rs2FromRs1 = Output(Bool())
    val rs2FromRs2 = Output(Bool())
  })

  val timer = WireInit(0.U(64.W))
  val logEnable = WireInit(false.B)
  val clean = WireInit(false.B)
  val dump = WireInit(false.B)
  dontTouch(timer)
  dontTouch(logEnable)
  dontTouch(clean)
  dontTouch(dump)

  val dut = Module(new FusionDecoder)

  dut.io.in(0).valid := io.valid0
  dut.io.in(0).bits := io.inst0
  dut.io.in(1).valid := io.valid1
  dut.io.in(1).bits := io.inst1
  for (i <- 2 until dut.io.in.length) {
    dut.io.in(i).valid := false.B
    dut.io.in(i).bits := 0.U
  }

  dut.io.inReady.foreach(_ := true.B)
  dut.io.dec.foreach(_ := 0.U.asTypeOf(new DecodedInst))

  io.outValid := dut.io.out(0).valid
  io.lsrc2Valid := dut.io.out(0).bits.lsrc2.valid
  io.lsrc2 := dut.io.out(0).bits.lsrc2.bits
  io.rs2FromRs1 := dut.io.info(0).rs2FromRs1
  io.rs2FromRs2 := dut.io.info(0).rs2FromRs2
}

class FusionDecoderSameSrcSpec extends XSTester {
  private def encodeR(funct7: Int, rs2: Int, rs1: Int, funct3: Int, rd: Int, opcode: Int): BigInt = {
    BigInt(((funct7 & 0x7f) << 25) | ((rs2 & 0x1f) << 20) | ((rs1 & 0x1f) << 15) |
      ((funct3 & 0x7) << 12) | ((rd & 0x1f) << 7) | (opcode & 0x7f))
  }

  private def encodeI(imm: Int, rs1: Int, funct3: Int, rd: Int, opcode: Int): BigInt = {
    BigInt((((imm & 0xfff) << 20) | ((rs1 & 0x1f) << 15) | ((funct3 & 0x7) << 12) |
      ((rd & 0x1f) << 7) | (opcode & 0x7f)) & 0xffffffffL)
  }

  private def encodeShiftI(shamt: Int, rs1: Int, funct3: Int, rd: Int, opcode: Int): BigInt = {
    BigInt((((shamt & 0x3f) << 20) | ((rs1 & 0x1f) << 15) | ((funct3 & 0x7) << 12) |
      ((rd & 0x1f) << 7) | (opcode & 0x7f)) & 0xffffffffL)
  }

  behavior of "FusionDecoder"
  it should "reject fusion when inst2 reuses the same source register" in {
    test(new FusionDecoderHarness()(config)).withAnnotations(Seq(TreadleBackendAnnotation)) { dut =>
      def drive(inst0: BigInt, inst1: BigInt): Unit = {
        dut.io.valid0.poke(true.B)
        dut.io.inst0.poke(inst0.U)
        dut.io.valid1.poke(true.B)
        dut.io.inst1.poke(inst1.U)
        dut.clock.step()
      }

      def clearInputs(): Unit = {
        dut.io.valid0.poke(false.B)
        dut.io.inst0.poke(0.U)
        dut.io.valid1.poke(false.B)
        dut.io.inst1.poke(0.U)
        dut.clock.step()
      }

      val slli1 = encodeShiftI(shamt = 1, rs1 = 6, funct3 = 0x1, rd = 5, opcode = 0x13)
      val addDestRs1 = encodeR(funct7 = 0x00, rs2 = 7, rs1 = 5, funct3 = 0x0, rd = 5, opcode = 0x33)
      val addDestRs2 = encodeR(funct7 = 0x00, rs2 = 5, rs1 = 7, funct3 = 0x0, rd = 5, opcode = 0x33)
      val addSameSrc = encodeR(funct7 = 0x00, rs2 = 5, rs1 = 5, funct3 = 0x0, rd = 5, opcode = 0x33)

      drive(slli1, addDestRs1)
      dut.io.outValid.expect(true.B)
      dut.io.lsrc2Valid.expect(true.B)
      dut.io.lsrc2.expect(7.U)
      dut.io.rs2FromRs1.expect(false.B)
      dut.io.rs2FromRs2.expect(true.B)
      clearInputs()

      drive(slli1, addDestRs2)
      dut.io.outValid.expect(true.B)
      dut.io.lsrc2Valid.expect(true.B)
      dut.io.lsrc2.expect(7.U)
      dut.io.rs2FromRs1.expect(true.B)
      dut.io.rs2FromRs2.expect(false.B)
      clearInputs()

      drive(slli1, addSameSrc)
      dut.io.outValid.expect(false.B)
      clearInputs()

      val andi1 = encodeI(imm = 1, rs1 = 9, funct3 = 0x7, rd = 8, opcode = 0x13)
      val addwDestRs1 = encodeR(funct7 = 0x00, rs2 = 10, rs1 = 8, funct3 = 0x0, rd = 8, opcode = 0x3b)
      val addwSameSrc = encodeR(funct7 = 0x00, rs2 = 8, rs1 = 8, funct3 = 0x0, rd = 8, opcode = 0x3b)

      drive(andi1, addwDestRs1)
      dut.io.outValid.expect(true.B)
      dut.io.lsrc2Valid.expect(true.B)
      dut.io.lsrc2.expect(10.U)
      dut.io.rs2FromRs1.expect(false.B)
      dut.io.rs2FromRs2.expect(true.B)
      clearInputs()

      drive(andi1, addwSameSrc)
      dut.io.outValid.expect(false.B)
      clearInputs()
    }
  }
}
EOF

rm -rf test_run_dir/FusionDecoder_should_reject_fusion_when_inst2_reuses_the_same_source_register

status=0
if timeout 1200s mill -i "xiangshan[chisel3].test.testOnly" pr2513.FusionDecoderSameSrcSpec; then
  result=PASS
else
  status=$?
  result=FAIL
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: fusiondecoder_same_src_guard ... $result"
echo "HWE_BENCH_RESULTS_END"

exit "$status"
