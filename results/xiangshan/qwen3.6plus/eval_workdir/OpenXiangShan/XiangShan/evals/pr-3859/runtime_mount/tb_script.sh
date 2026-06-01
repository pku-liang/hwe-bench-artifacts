#!/bin/bash
set -euo pipefail

cd /home/xiangshan

export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export VERILATOR_ROOT="${VERILATOR_ROOT:-/tools/verilator}"
export RISCV_HOME="${RISCV_HOME:-/tools/riscv}"
export MILL_NO_SERVER=1
export MILL_VERSION="$(tr -d ' \t\r\n' < .mill-version)"

mkdir -p src/test/scala/xiangshan

cat > src/test/scala/xiangshan/RVCFsOffTest.scala <<'EOF'
package xiangshan

import chisel3._
import chiseltest._
import freechips.rocketchip.rocket.ExpandedInstruction
import org.chipsalliance.cde.config.Parameters
import xiangshan.frontend.RVCExpander

class RVCFsOffHarness(implicit p: Parameters) extends Module {
  val io = IO(new Bundle {
    val in = Input(UInt(32.W))
    val fsIsOff = Input(Bool())
    val ill = Output(Bool())
    val decodedBits = Output(UInt(32.W))
    val selectedBits = Output(UInt(32.W))
  })

  val expander = Module(new RVCExpander)
  val ports = expander.io.elements

  ports("in").asInstanceOf[UInt] := io.in
  ports.get("fsIsOff").foreach(_.asInstanceOf[Bool] := io.fsIsOff)

  val decoded = ports("out").asInstanceOf[ExpandedInstruction]
  val ill = ports("ill").asInstanceOf[Bool]

  io.ill := ill
  io.decodedBits := decoded.bits
  io.selectedBits := Mux(ill, io.in, decoded.bits)
}

class RVCFsOffTest extends XSTester {
  behavior of "RVCExpander"

  it should "treat compressed floating-point loads as illegal when fs is off" in {
    test(new RVCFsOffHarness()(config)).withAnnotations(testAnnos) { dut =>
      val cFldspFa0 = "h00003512".U(32.W)

      dut.io.in.poke(cFldspFa0)
      dut.io.fsIsOff.poke(false.B)
      dut.clock.step()
      dut.io.ill.expect(false.B)

      dut.io.fsIsOff.poke(true.B)
      dut.clock.step()
      dut.io.ill.expect(true.B)
      dut.io.selectedBits.expect(cFldspFa0)
    }
  }
}
EOF

# The harness applies the superproject patch with git-apply, which updates the
# XiangShan sources but does not materialize the referenced rocket-chip
# submodule commit. Patch the submodule sources only when XiangShan expects the
# new fsIsOff-aware RVCDecoder API and rocket-chip is still at the old API.
if rg -q 'RVCDecoder\(io\.in, io\.fsIsOff' src/main/scala/xiangshan/frontend/PreDecode.scala \
  && ! rg -q 'class RVCDecoder\(x: UInt, fsIsOff: Bool' rocket-chip/src/main/scala/rocket/RVC.scala; then
  cat > /home/xiangshan/rocket-chip-rvc-fs.patch <<'EOF'
diff --git a/rocket-chip/src/main/scala/rocket/Frontend.scala b/rocket-chip/src/main/scala/rocket/Frontend.scala
index 7c078a99129..708b14ca0e9 100644
--- a/rocket-chip/src/main/scala/rocket/Frontend.scala
+++ b/rocket-chip/src/main/scala/rocket/Frontend.scala
@@ -240,7 +240,7 @@ class FrontendModule(outer: Frontend) extends LazyModuleImp(outer)
       val rvcBranch = bits === Instructions.C_BEQZ || bits === Instructions.C_BNEZ
       val rvcJAL = (xLen == 32).B && bits === Instructions32.C_JAL
       val rvcJump = bits === Instructions.C_J || rvcJAL
-      val rvcImm = Mux(bits(14), new RVCDecoder(bits, xLen, fLen).bImm.asSInt, new RVCDecoder(bits, xLen, fLen).jImm.asSInt)
+      val rvcImm = Mux(bits(14), new RVCDecoder(bits, false.B, xLen, fLen).bImm.asSInt, new RVCDecoder(bits, false.B, xLen, fLen).jImm.asSInt) // FIXME: fsIsOff is only used in XiangShan, not in rocket-chip
       val rvcJR = bits === Instructions.C_MV && bits(6,2) === 0.U
       val rvcReturn = rvcJR && BitPat("b00?01") === bits(11,7)
       val rvcJALR = bits === Instructions.C_ADD && bits(6,2) === 0.U
diff --git a/rocket-chip/src/main/scala/rocket/IBuf.scala b/rocket-chip/src/main/scala/rocket/IBuf.scala
index c0a383d79ca..6c9d0558be1 100644
--- a/rocket-chip/src/main/scala/rocket/IBuf.scala
+++ b/rocket-chip/src/main/scala/rocket/IBuf.scala
@@ -85,6 +85,7 @@ class IBuf(implicit p: Parameters) extends CoreModule {
   def expand(i: Int, j: UInt, curInst: UInt): Unit = if (i < retireWidth) {
     val exp = Module(new RVCExpander)
     exp.io.in := curInst
+    exp.io.fsIsOff := false.B // FIXME: used only in XiangShan, not in rocket-chip
     io.inst(i).bits.inst := exp.io.out
     io.inst(i).bits.raw := curInst
 
diff --git a/rocket-chip/src/main/scala/rocket/RVC.scala b/rocket-chip/src/main/scala/rocket/RVC.scala
index 6a07532973c..a079b21ab2b 100644
--- a/rocket-chip/src/main/scala/rocket/RVC.scala
+++ b/rocket-chip/src/main/scala/rocket/RVC.scala
@@ -20,8 +20,10 @@ class ExpandedInstruction extends Bundle {
 /* RVCDecoder
   Intended for OpenXiangShan/XiangShan use only,
   assume M-ext, B-ext is implemented, also Zcb-ext as per RVA23
+
+  fsIsOff indicates whether f/d-extention is enabled by CSR, `mstatus.fs === 0.U` for example
 */
-class RVCDecoder(x: UInt, xLen: Int, fLen: Int, useAddiForMv: Boolean = false) {
+class RVCDecoder(x: UInt, fsIsOff: Bool, xLen: Int, fLen: Int, useAddiForMv: Boolean = false) {
   def inst(bits: UInt, rd: UInt = x(11,7), rs1: UInt = x(19,15), rs2: UInt = x(24,20), rs3: UInt = x(31,27)) = {
     val res = Wire(new ExpandedInstruction)
     res.bits := bits
@@ -204,12 +206,17 @@ class RVCDecoder(x: UInt, xLen: Int, fLen: Int, useAddiForMv: Boolean = false) {
 
   def q0_ill = {
     def immz = !(x(12, 5).orR)
-    def fld = if (fLen >= 64) false.B else true.B
-    def flw32 = if (xLen == 64 || fLen >= 32) false.B else true.B
+    /* lsq_flsd (lq_fld / sq_fsd) is:
+     * - for RV128, lq / sq, is always legal
+     * - for RV32/64, fld / fsd, need d-extension and !fsIsOff, otherwise illegal
+     * lsw is always legal
+     * lsd_flsw is similar to lsq_flsd, just int for RV64/128 and fp for RV32, fp need only f-extension
+     */
+    def lsq_flsd = if (xLen == 128) false.B else if (fLen >= 64) fsIsOff else true.B
+    def lsw = false.B
+    def lsd_flsw = if (xLen >= 64) false.B else if (fLen >= 32) fsIsOff else true.B
     def ldst_zcb = x(12) || (x(11) && x(10) && x(6))
-    def fsd = if (fLen >= 64) false.B else true.B
-    def fsw32 = if (xLen == 64 || fLen >= 32) false.B else true.B
-    Seq(immz, fld, false.B, flw32, ldst_zcb, fsd, false.B, fsw32)
+    Seq(immz, lsq_flsd, lsw, lsd_flsw, ldst_zcb, lsq_flsd, lsw, lsd_flsw)
   }
 
   def q1_ill = {
@@ -221,13 +228,18 @@ class RVCDecoder(x: UInt, xLen: Int, fLen: Int, useAddiForMv: Boolean = false) {
   }
 
   def q2_ill = {
-    def fldsp = if (fLen >= 64) false.B else true.B
     def rd0 = rd === 0.U
-    def flwsp = if (xLen == 64) rd0 else if (fLen >= 32) false.B else true.B
-    def jr_res = !(x(12 ,2).orR)
-    def fsdsp = if (fLen >= 64) false.B else true.B
-    def fswsp32 = if (xLen == 64) false.B else if (fLen >= 32) false.B else true.B
-    Seq(false.B, fldsp, rd0, flwsp, jr_res, fsdsp, false.B, fswsp32)
+    // similar to lsq_flsd / lsw / lsq_flsw in q0_ill. But rd === 0.U is reserved for lwsp / ldsp / lqsp
+    def lqsp_fldsp = if (xLen == 128) rd0 else if (fLen >= 64) fsIsOff else true.B
+    def lwsp = rd0
+    def ldsp_flwsp = if (xLen >= 64) rd0 else if (fLen >= 32) fsIsOff else true.B
+    // no reserved rd === 0.U for swsp / sdsp / sqsp
+    def sqsp_fsdsp = if (xLen == 128) false.B else if (fLen >= 64) fsIsOff else true.B
+    def swsp = false.B
+    def sdsp_fswsp = if (xLen >= 64) false.B else if (fLen >= 32) fsIsOff else true.B
+
+    def jr_res = !(x(12, 2).orR)
+    Seq(false.B, lqsp_fldsp, lwsp, ldsp_flwsp, jr_res, sqsp_fsdsp, swsp, sdsp_fswsp)
   }
   def q3_ill = Seq.fill(8)(false.B)
 
@@ -240,6 +252,7 @@ class RVCDecoder(x: UInt, xLen: Int, fLen: Int, useAddiForMv: Boolean = false) {
 class RVCExpander(useAddiForMv: Boolean = false)(implicit val p: Parameters) extends Module with HasCoreParameters {
   val io = IO(new Bundle {
     val in = Input(UInt(32.W))
+    val fsIsOff = Input(Bool())
     val out = Output(new ExpandedInstruction)
     val rvc = Output(Bool())
     val ill = Output(Bool())
@@ -247,12 +260,12 @@ class RVCExpander(useAddiForMv: Boolean = false)(implicit val p: Parameters) ext
 
   if (usingCompressed) {
     io.rvc := io.in(1,0) =/= 3.U
-    val decoder = new RVCDecoder(io.in, p(XLen), fLen, useAddiForMv)
+    val decoder = new RVCDecoder(io.in, io.fsIsOff, p(XLen), fLen, useAddiForMv)
     io.out := decoder.decode
     io.ill := decoder.ill
   } else {
     io.rvc := false.B
-    io.out := new RVCDecoder(io.in, p(XLen), fLen, useAddiForMv).passthrough
+    io.out := new RVCDecoder(io.in, io.fsIsOff, p(XLen), fLen, useAddiForMv).passthrough
     io.ill := false.B // only used for RVC
   }
 }
EOF
  patch -p1 < /home/xiangshan/rocket-chip-rvc-fs.patch
fi

rm -rf out

echo "HWE_BENCH_RESULTS_START"
if mill -i xiangshan.test.testOnly xiangshan.RVCFsOffTest; then
  echo "TEST: rvc_fs_off_illegal ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  status=$?
  echo "TEST: rvc_fs_off_illegal ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "$status"
fi
