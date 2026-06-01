#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export JAVA_HOME=/opt/jdk8
export PATH="$JAVA_HOME/bin:/tools/riscv/bin:$PATH"
export VERILATOR_ROOT=/tools/verilator

git checkout -f d3bc1341aa767057434dae286644da12aacddc41
git submodule update --init chisel3 firrtl hardfloat riscv-tools
git -C riscv-tools submodule update --init riscv-fesvr

cat > project/plugins.sbt <<'EOF'
addSbtPlugin("com.eed3si9n" % "sbt-buildinfo" % "0.7.0")
addSbtPlugin("org.xerial.sbt" % "sbt-pack" % "0.9.3")
EOF

cat > chisel3/project/plugins.sbt <<'EOF'
resolvers += Classpaths.sbtPluginReleases
addSbtPlugin("com.eed3si9n" % "sbt-buildinfo" % "0.7.0")
EOF

sed -i \
  -e '/enablePlugins(SiteScaladocPlugin)/d' \
  -e '/enablePlugins(GhpagesPlugin)/d' \
  -e '/enablePlugins(ScalaUnidocPlugin)/d' \
  -e '/git.remoteRepo := "git@github.com:freechipsproject\/chisel3.git"/d' \
  -e '/aggregate in coverageReport := true/d' \
  chisel3/build.sbt

cat > firrtl/project/plugins.sbt <<'EOF'
resolvers += Classpaths.sbtPluginReleases
addSbtPlugin("com.eed3si9n" % "sbt-assembly" % "0.14.6")
addSbtPlugin("com.simplytyped" % "sbt-antlr4" % "0.8.1")
addSbtPlugin("com.github.gseitz" % "sbt-protobuf" % "0.6.3")
libraryDependencies += "com.github.os72" % "protoc-jar" % "3.5.1.1"
EOF

sed -i \
  -e '/enablePlugins(SiteScaladocPlugin)/d' \
  -e '/enablePlugins(GhpagesPlugin)/d' \
  -e '/enablePlugins(ScalaUnidocPlugin)/d' \
  -e '/git.remoteRepo := "git@github.com:freechipsproject\/firrtl.git"/d' \
  -e '/doc in Compile := (doc in ScalaUnidoc).value/d' \
  firrtl/build.sbt

python3 - <<'PY'
from pathlib import Path
p = Path("/home/rocket-chip/src/main/scala/amba/axi4/Test.scala")
s = p.read_text()
old = "  val error= LazyModule(new TLError(ErrorParams(Seq(AddressSet(0x1800, 0xff)), maxAtomic = 8, maxTransfer = 256)))\n"
new = "  val error= LazyModule(new TLRAM(AddressSet(0x1800, 0xff)))\n"
if old in s:
    p.write_text(s.replace(old, new))
PY

cat > src/main/scala/unittest/HintHandlerReproConfig.scala <<'EOF'
package freechips.rocketchip.unittest

import Chisel._
import freechips.rocketchip.config._
import freechips.rocketchip.devices.tilelink.TLROM
import freechips.rocketchip.diplomacy._
import freechips.rocketchip.subsystem.BaseSubsystemConfig
import freechips.rocketchip.tilelink._

class HintHandlerStress(txns: Int)(implicit p: Parameters) extends LazyModule {
  val fuzz = LazyModule(new TLFuzzer(txns))
  val model = LazyModule(new TLRAMModel("HintHandler"))
  val ram1 = LazyModule(new TLRAM(AddressSet(0x0,   0x3ff)))
  val ram2 = LazyModule(new TLRAM(AddressSet(0x400, 0x3ff)))
  val rom = LazyModule(new TLROM(0x800, 0x400, Seq.fill(128)(0.toByte)))
  val xbar = LazyModule(new TLXbar)

  (ram1.node
    := TLDelayer(0.1)
    := TLHintHandler()
    := TLDelayer(0.1)
    := TLHintHandler()
    := TLDelayer(0.1)
    := TLFragmenter(4, 64)
    := xbar.node)
  (ram2.node
    := TLFragmenter(4, 64)
    := TLDelayer(0.1)
    := TLHintHandler()
    := xbar.node)
  (rom.node
    := TLFragmenter(4, 64)
    := xbar.node)
  (xbar.node
    := TLDelayer(0.1)
    := TLHintHandler()
    := TLDelayer(0.1)
    := model.node
    := fuzz.node)

  lazy val module = new LazyModuleImp(this) with UnitTestModule {
    io.finished := fuzz.module.io.finished
  }
}

class HintHandlerStressTest(txns: Int = 5000, timeout: Int = 500000)(implicit p: Parameters) extends UnitTest(timeout) {
  val dut = Module(LazyModule(new HintHandlerStress(txns)).module)
  io.finished := dut.io.finished
}

class WithHintHandlerReproTest extends Config((site, here, up) => {
  case UnitTests => (q: Parameters) => {
    implicit val p = q
    Seq(Module(new HintHandlerStressTest(txns = 5000, timeout = 500000)))
  }
})

class HintHandlerReproConfig extends Config(new WithHintHandlerReproTest ++ new BaseSubsystemConfig)
EOF

cat > dummy.S <<'EOF'
.section .text
.globl _start
_start:
  li a0, 0
1:
  j 1b
EOF
/tools/riscv/bin/riscv64-unknown-elf-gcc -nostdlib -static -march=rv64imac -mabi=lp64 -Ttext=0x80000000 -o dummy.elf dummy.S

export SBT="java -Xmx4G -Xss8M -XX:+IgnoreUnrecognizedVMOptions -jar /home/rocket-chip/sbt-launch.jar ++2.12.4"
make -C firrtl root_dir=/home/rocket-chip/firrtl build-scala SBT="$SBT"
mkdir -p lib chisel3/lib
cp -f firrtl/utils/bin/firrtl.jar lib/firrtl.jar
cp -f firrtl/utils/bin/firrtl.jar chisel3/lib/firrtl.jar

grep -q stdexcept riscv-tools/riscv-fesvr/fesvr/dtm.cc || sed -i '1i #include <stdexcept>' riscv-tools/riscv-fesvr/fesvr/dtm.cc
rm -rf riscv-tools/riscv-fesvr/build local-riscv
mkdir -p riscv-tools/riscv-fesvr/build
(
  cd riscv-tools/riscv-fesvr/build
  ../configure --prefix=/home/rocket-chip/local-riscv
  make -j2
  make install
)

export RISCV=/home/rocket-chip/local-riscv
export RISCV_HOME=/home/rocket-chip/local-riscv
make -C emulator PROJECT=freechips.rocketchip.unittest CONFIG=HintHandlerReproConfig INSTALLED_VERILATOR=/tools/verilator/bin/verilator -j1 emulator-freechips.rocketchip.unittest-HintHandlerReproConfig

# Stage 5: truncate git history to prevent leakage
cd /home/rocket-chip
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
