#!/bin/bash
set -euo pipefail

cd /home/xiangshan

BASE_SHA=6d96ebcdf9d3eae58ba4f8fb77cd071191c29e49
export MILL_VERSION=0.7.4
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64

git checkout -f "$BASE_SHA"

# This commit points berkeley-hardfloat at a dead RISCVERS URL.
git config -f .gitmodules submodule.berkeley-hardfloat.url https://github.com/ucb-bar/berkeley-hardfloat.git
git submodule sync berkeley-hardfloat
git submodule update --init --force \
  api-config-chipsalliance \
  block-inclusivecache-sifive \
  chiseltest \
  rocket-chip \
  timingScripts \
  berkeley-hardfloat

# HardFloat's nested submodules still use git:// URLs in this snapshot.
git -C berkeley-hardfloat config -f .gitmodules submodule.berkeley-softfloat-3.url https://github.com/ucb-bar/berkeley-softfloat-3.git
git -C berkeley-hardfloat config -f .gitmodules submodule.berkeley-testfloat-3.url https://github.com/ucb-bar/berkeley-testfloat-3.git
git -C berkeley-hardfloat submodule sync
git -C berkeley-hardfloat submodule update --init --recursive --force

/usr/local/bin/install-mill-version "$MILL_VERSION"

mkdir -p build/pr739 src/test/scala/pr739

cat > src/test/scala/pr739/Pr739HoldReadRepro.scala <<'EOF'
package pr739

import chisel3._
import chisel3.util._
import chisel3.stage.ChiselGeneratorAnnotation
import top.{Parameters => XSParameters, XiangShanStage}
import xiangshan.cache.{L1plusCacheMetadataArray, L1plusCacheMetadata}

class Pr739HoldReadReproTop extends Module {
  override def desiredName: String = "Pr739HoldReadReproTop"

  val io = IO(new Bundle {
    val done = Output(Bool())
    val failed = Output(Bool())
  })

  val dut = Module(new L1plusCacheMetadataArray)

  val targetSet = 3.U(dut.idxBits.W)
  val targetTag = "h155".U(dut.tagBits.W)
  val targetWay = 1.U(dut.nWays.W)

  val sWrite :: sRead :: sPrime :: sHold :: sDone :: Nil = Enum(5)
  val state = RegInit(sWrite)
  val holdCycles = RegInit(0.U(4.W))
  val failedReg = RegInit(false.B)
  val doneReg = RegInit(false.B)

  dut.io.flush := false.B
  dut.io.write.valid := false.B
  dut.io.write.bits := 0.U.asTypeOf(dut.io.write.bits)
  dut.io.read.valid := false.B
  dut.io.read.bits := 0.U.asTypeOf(dut.io.read.bits)

  dut.io.write.bits.tagIdx := targetSet
  dut.io.write.bits.validIdx := targetSet
  dut.io.write.bits.way_en := targetWay
  dut.io.write.bits.tag := targetTag
  dut.io.write.bits.data := L1plusCacheMetadata(targetTag, true.B, false.B)

  dut.io.read.bits.tagIdx := targetSet
  dut.io.read.bits.validIdx := targetSet
  dut.io.read.bits.way_en := targetWay
  dut.io.read.bits.tag := targetTag

  switch(state) {
    is(sWrite) {
      dut.io.write.valid := true.B
      when(dut.io.write.ready) {
        state := sRead
      }
    }
    is(sRead) {
      dut.io.read.valid := true.B
      when(dut.io.read.ready) {
        state := sPrime
      }
    }
    is(sPrime) {
      when(!dut.io.resp(0).valid || dut.io.resp(0).error || dut.io.resp(0).tag =/= targetTag) {
        failedReg := true.B
      }
      state := sHold
    }
    is(sHold) {
      when(!dut.io.resp(0).valid || dut.io.resp(0).error || dut.io.resp(0).tag =/= targetTag) {
        failedReg := true.B
      }
      holdCycles := holdCycles + 1.U
      when(holdCycles === 7.U) {
        doneReg := true.B
        state := sDone
      }
    }
    is(sDone) {
      doneReg := true.B
    }
  }

  io.done := doneReg
  io.failed := failedReg
}

object Pr739Main extends App {
  XSParameters.set(XSParameters.debugParameters)
  XiangShanStage.execute(args, Seq(ChiselGeneratorAnnotation(() => new Pr739HoldReadReproTop)))
}
EOF

MILL_VERSION="$MILL_VERSION" JAVA_HOME="$JAVA_HOME" /usr/local/bin/mill -i XiangShan.test.runMain \
  pr739.Pr739Main \
  -X verilog \
  -td build/pr739 \
  --full-stacktrace \
  --output-file Pr739HoldReadReproTop.v \
  --infer-rw \
  --repl-seq-mem \
  -c:pr739.Pr739Main:-o:build/pr739/Pr739HoldReadReproTop.conf

# Stage 5: truncate git history to prevent leakage
cd /home/xiangshan
echo "[INFO] Truncating git history (remove remotes/extra refs/reflog/unreachable objects)"

cur="$(git symbolic-ref --quiet --short HEAD || true)"
if [[ -z "$cur" ]]; then
  git checkout -B hwe-base
  cur="hwe-base"
fi

git remote | xargs -r -n1 git remote remove
git for-each-ref --format='%(refname)' refs   | awk -v cur="refs/heads/$cur" '$0 != cur'   | xargs -r -n1 -I{} git update-ref -d {}

git branch --unset-upstream || true
git reflog expire --expire=now --all
git gc --prune=now
git fsck --full --no-reflogs --unreachable --dangling

# Clean submodule git metadata (flatten into plain directories)
git submodule absorbgitdirs --recursive || true
rm -rf .git/modules
find . -path '*/.git' \( -type f -o -type l \) -delete

# Commit all working tree changes (prepare_script may have left untracked/modified files).
# This ensures: (1) git reset --hard returns to a clean baseline with all env prep intact,
# (2) git diff $BASE_SHA --cached only captures agent changes, not prepare_script residue.
git add -A
git diff --cached --quiet || git -c user.name=hwe-bench -c user.email=hwe-bench@localhost commit -m "baseline"

# Record baseline commit for runtime scripts (test-run.sh / fix-run.sh)
git rev-parse HEAD > /home/base_commit.txt
echo "[INFO] Baseline commit: $(cat /home/base_commit.txt)"

echo "[INFO] Environment preparation complete"
