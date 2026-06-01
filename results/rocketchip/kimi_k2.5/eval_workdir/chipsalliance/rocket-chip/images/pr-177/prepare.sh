#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

git reset --hard
git clean -fdx
git checkout ecd1af326c49e8fbf27e32f8da0da1920c66ffcd

export HOME=/home/rocket-chip/home
mkdir -p \
  "$HOME" \
  /home/rocket-chip/.sbt \
  /home/rocket-chip/logs \
  /home/rocket-chip/bench_assets \
  /home/rocket-chip/bench_tools \
  /home/rocket-chip/.prepare-cache

for path in chisel2 context-dependent-environments dramsim2 groundtest hardfloat junctions uncore rocket; do
  git rm --cached -r "$path" >/dev/null 2>&1 || true
done

rm -rf \
  chisel2 \
  context-dependent-environments \
  dramsim2 \
  groundtest \
  hardfloat \
  junctions \
  uncore \
  rocket \
  bench_assets/rocket_fixed \
  .prepare-cache/*

fetch_repo() {
  local dir="$1"
  local url="$2"
  local sha="$3"
  git init -q "$dir"
  git -C "$dir" fetch --depth 1 "$url" "$sha"
  git -C "$dir" checkout -q FETCH_HEAD
  rm -rf "$dir/.git"
}

fetch_repo chisel2 https://github.com/ucb-bar/chisel.git 9d9672bb69e9d6168ab3779f0ed543d5ad190dee
fetch_repo context-dependent-environments https://github.com/ucb-bar/context-dependent-environments dc0537b4a3c486d10cad6d0cf33547aef8bfbbbb
fetch_repo dramsim2 https://github.com/dramninjasUMD/DRAMSim2.git 0b3ee6799a523fc40973dae8dc967ece6f2e3bb9
fetch_repo groundtest https://github.com/mwachs5/groundtest.git a19dd134462155e89387a338b0aad29629009164
fetch_repo hardfloat https://github.com/ucb-bar/berkeley-hardfloat.git 45f346678d0d6acfe894daa6321058b5857dfc72
fetch_repo junctions https://github.com/lowRISC/junctions.git 36ecbfdfb56f185e5df3142602a9e1f12742f48d
fetch_repo uncore https://github.com/khkwok/uncore.git ad95aa79ce2aa694fa628c5f1cab101676581f0e

git clone --filter=blob:none https://github.com/chipsalliance/rocket.git /home/rocket-chip/.prepare-cache/rocket-hist >/dev/null 2>&1
git -C /home/rocket-chip/.prepare-cache/rocket-hist archive dcfcac953002ad574fa7edc38992703cbcab715d^ rocket | tar -x -C /home/rocket-chip
git -C /home/rocket-chip/.prepare-cache/rocket-hist archive dcfcac953002ad574fa7edc38992703cbcab715d rocket | tar -x -C /home/rocket-chip/bench_assets
mv /home/rocket-chip/bench_assets/rocket /home/rocket-chip/bench_assets/rocket_fixed
rm -rf /home/rocket-chip/.prepare-cache/rocket-hist

cat > /home/rocket-chip/bench_assets/gitlink_map.tsv <<'EOF'
rocket	e7920fe9cf42f4e617aed7d4b9f60a6c721d996a	/home/rocket-chip/bench_assets/rocket_fixed
EOF

cat > /home/rocket-chip/bench_tools/apply_gitlink_patch.py <<'EOF'
#!/usr/bin/env python3
import pathlib
import shutil
import sys

MAP_PATH = pathlib.Path("/home/rocket-chip/bench_assets/gitlink_map.tsv")


def load_map():
    mapping = {}
    for line in MAP_PATH.read_text().splitlines():
        if not line.strip():
            continue
        path, sha, src = line.split("\t")
        mapping[(path, sha)] = pathlib.Path(src)
    return mapping


def replace_tree(dst: pathlib.Path, src: pathlib.Path) -> None:
    if dst.exists() or dst.is_symlink():
        if dst.is_dir() and not dst.is_symlink():
            shutil.rmtree(dst)
        else:
            dst.unlink()
    shutil.copytree(src, dst, symlinks=True)


def parse_updates(text: str):
    updates = []
    current_path = None
    current_new = None

    for line in text.splitlines():
        if line.startswith("diff --git a/"):
            if current_path and current_new:
                updates.append((current_path, current_new))
            parts = line.split()
            if len(parts) >= 4 and parts[2].startswith("a/") and parts[3].startswith("b/"):
                left = parts[2][2:]
                right = parts[3][2:]
                current_path = left if left == right else None
            else:
                current_path = None
            current_new = None
            continue

        if current_path and line.startswith("index ") and line.endswith(" 160000"):
            current_new = line.split()[1].split("..", 1)[1]
            continue

        if current_path and line.startswith("+Subproject commit "):
            current_new = line.rsplit(" ", 1)[1]

    if current_path and current_new:
        updates.append((current_path, current_new))

    return updates


def main() -> int:
    if len(sys.argv) != 2:
        return 2
    patch_text = pathlib.Path(sys.argv[1]).read_text()
    mapping = load_map()
    updates = parse_updates(patch_text)
    if not updates:
        return 1

    handled = 0
    for rel, sha in updates:
        src = mapping.get((rel, sha))
        if src is None or not src.exists():
            return 1
        replace_tree(pathlib.Path("/home/rocket-chip") / rel, src)
        handled += 1
    return 0 if handled == len(updates) else 1


if __name__ == "__main__":
    raise SystemExit(main())
EOF
chmod +x /home/rocket-chip/bench_tools/apply_gitlink_patch.py

cat > /home/rocket-chip/bench_tools/git <<'EOF'
#!/bin/bash
set -euo pipefail

REAL_GIT=/usr/bin/git

if [[ "${1:-}" == "apply" ]]; then
  patch_path=""
  for arg in "$@"; do
    case "$arg" in
      -*)
        ;;
      *)
        patch_path="$arg"
        ;;
    esac
  done
  if [[ -n "$patch_path" ]] && [[ -f "$patch_path" ]]; then
    if python3 /home/rocket-chip/bench_tools/apply_gitlink_patch.py "$patch_path"; then
      exit 0
    fi
  fi
  exec "$REAL_GIT" "$@"
fi

exec "$REAL_GIT" "$@"
EOF
chmod +x /home/rocket-chip/bench_tools/git
export PATH="/home/rocket-chip/bench_tools:$PATH"

python3 - <<'EOF'
from pathlib import Path
path = Path("/etc/rocket_chip_tools_path.sh")
text = path.read_text()
line = 'export PATH="/home/rocket-chip/bench_tools:$PATH"\n'
if line not in text:
    path.write_text(line + text)
EOF

cat > /home/rocket-chip/project/plugins.sbt <<'EOF'
resolvers += Resolver.url("scalasbt", new java.net.URL("https://repo.scala-sbt.org/scalasbt/sbt-plugin-releases"))(Resolver.ivyStylePatterns)
addSbtPlugin("com.eed3si9n" % "sbt-buildinfo" % "0.6.1")
EOF

cat > /home/rocket-chip/.sbt/repositories <<'EOF'
[repositories]
local
maven-central: https://repo1.maven.org/maven2/
sbt-ivy-releases: https://repo.scala-sbt.org/scalasbt/ivy-releases/, [organization]/[module]/[revision]/ivys/ivy.xml, [organization]/[module]/[revision]/[type]s/[artifact](-[classifier]).[ext]
sbt-plugin-releases: https://repo.scala-sbt.org/scalasbt/sbt-plugin-releases/, [organization]/[module]/(scala_[scalaVersion]/)(sbt_[sbtVersion]/)[revision]/ivys/ivy.xml, [organization]/[module]/(scala_[scalaVersion]/)(sbt_[sbtVersion]/)[revision]/[type]s/[artifact](-[classifier]).[ext]
typesafe-releases: https://repo.typesafe.com/typesafe/releases/
EOF

cat > /home/rocket-chip/context-dependent-environments/build.sbt <<'EOF'
organization := "edu.berkeley.cs"

version := "1.0"

name := "cde"

scalaVersion := "2.11.6"
EOF

cat > /home/rocket-chip/junctions/build.sbt <<'EOF'
organization := "edu.berkeley.cs"

version := "1.0"

name := "junctions"

scalaVersion := "2.11.6"

libraryDependencies ++= (Seq("chisel","cde").map {
  dep: String => sys.props.get(dep + "Version") map { "edu.berkeley.cs" %% dep % _ }}).flatten
EOF

cat > /home/rocket-chip/uncore/build.sbt <<'EOF'
organization := "edu.berkeley.cs"

version := "2.0"

name := "uncore"

scalaVersion := "2.11.6"

libraryDependencies ++= (Seq("chisel","junctions","cde").map {
  dep: String => sys.props.get(dep + "Version") map { "edu.berkeley.cs" %% dep % _ }}).flatten
EOF

for f in \
  /home/rocket-chip/context-dependent-environments/project/plugins.sbt \
  /home/rocket-chip/junctions/project/plugins.sbt \
  /home/rocket-chip/uncore/project/plugins.sbt; do
  cat > "$f" <<'EOF'
// Documentation plugins are disabled for benchmark preparation.
EOF
done

perl -0pi -e 's/Some\(Vec\(nMemChannels, Clock\(INPUT\)\)\)/Some(Seq.fill(nMemChannels)(Clock(INPUT)))/g; s/Some\(Vec\(p\(NExtBusAXIChannels\), Clock\(INPUT\)\)\)/Some(Seq.fill(p(NExtBusAXIChannels))(Clock(INPUT)))/g; s/Some\(Vec\(p\(NExtMMIOAXIChannels\), Clock\(INPUT\)\)\)/Some(Seq.fill(p(NExtMMIOAXIChannels))(Clock(INPUT)))/g' /home/rocket-chip/src/main/scala/RocketChip.scala

cat > /home/rocket-chip/src/main/scala/LRSCBugRepro.scala <<'EOF'
package rocketchip

import Chisel._
import cde.Parameters
import rocket._
import uncore.constants._
import uncore.coherence._
import uncore.agents._
import uncore.tilelink._

class MSHRLRSCHarness(implicit p: Parameters) extends Module {
  private implicit val cacheP = p.alterPartial({ case CacheName => "L1D"; case TLId => "L1toL2" })
  val io = new Bundle {
    val done = Bool(OUTPUT)
    val observedState = UInt(OUTPUT, width = 8)
    val expectedCleanState = UInt(OUTPUT, width = 8)
    val expectedDirtyState = UInt(OUTPUT, width = 8)
  }

  val mshr = Module(new MSHR(0)(cacheP))

  val grant = Wire(new GrantFromSrc()(cacheP))
  grant.manager_id := UInt(0)
  grant.is_builtin_type := Bool(false)
  grant.g_type := UInt(1)
  grant.client_xact_id := UInt(0)
  grant.manager_xact_id := UInt(0)
  grant.addr_beat := UInt(0)
  grant.data := UInt(0)

  val cleanState = ClientMetadata.onReset(cacheP).onGrant(grant, M_XLR).state
  val dirtyState = ClientMetadata.onReset(cacheP).onGrant(grant, M_XWR).state

  io.expectedCleanState := cleanState
  io.expectedDirtyState := dirtyState

  val reqBits = Wire(new MSHRReqInternal()(cacheP))
  reqBits.phys := Bool(true)
  reqBits.addr := UInt(0)
  reqBits.tag := UInt(0)
  reqBits.cmd := M_XRD
  reqBits.typ := MT_W
  reqBits.sdq_id := UInt(0)
  reqBits.tag_match := Bool(false)
  reqBits.old_meta.tag := UInt(0)
  reqBits.old_meta.coh.state := ClientMetadata.onReset(cacheP).state
  reqBits.way_en := UInt(1)

  mshr.io.req_bits := reqBits
  mshr.io.req_pri_val := Bool(false)
  mshr.io.req_sec_val := Bool(false)
  mshr.io.mem_req.ready := Bool(true)
  mshr.io.meta_read.ready := Bool(true)
  mshr.io.meta_write.ready := Bool(true)
  mshr.io.replay.ready := Bool(true)
  mshr.io.mem_grant.valid := Bool(false)
  mshr.io.mem_grant.bits := grant
  mshr.io.mem_finish.ready := Bool(true)
  mshr.io.wb_req.ready := Bool(true)

  val sPrimary :: sSecondary :: sWaitMemReq :: sGrant :: sDone :: Nil = Enum(UInt(), 5)
  val state = Reg(init = sPrimary)
  val observedState = Reg(init = UInt(0, width = 8))

  when (state === sPrimary) {
    reqBits.cmd := M_XLR
    mshr.io.req_pri_val := Bool(true)
    when (mshr.io.req_pri_rdy) {
      state := sSecondary
    }
  }

  when (state === sSecondary) {
    reqBits.cmd := M_XSC
    mshr.io.req_sec_val := Bool(true)
    when (mshr.io.req_sec_rdy) {
      state := sWaitMemReq
    }
  }

  when (state === sWaitMemReq) {
    when (mshr.io.mem_req.valid) {
      state := sGrant
    }
  }

  when (state === sGrant) {
    mshr.io.mem_grant.valid := Bool(true)
    when (mshr.io.meta_write.valid) {
      observedState := mshr.io.meta_write.bits.data.coh.state
      state := sDone
    }
  }

  io.done := state === sDone
  io.observedState := observedState
}

class MSHRLRSCHarnessTester(c: MSHRLRSCHarness) extends Tester(c) {
  var cycles = 0
  while (peek(c.io.done) == BigInt(0) && cycles < 64) {
    step(1)
    cycles += 1
  }

  expect(c.io.done, 1, "MSHR harness timed out")
  val observed = peek(c.io.observedState)
  val clean = peek(c.io.expectedCleanState)
  val dirty = peek(c.io.expectedDirtyState)
  println(s"observed_state=$observed clean_state=$clean dirty_state=$dirty cycles=$cycles")
  expect(c.io.observedState, dirty, "LR+SC refill should mark the line dirty")
}

object LRSCBugRepro extends App {
  val params = Parameters.root((new DefaultConfig).toInstance)
  val testArgs = Array(
    "--backend", "c",
    "--compile",
    "--test",
    "--genHarness",
    "--targetDir", "/home/rocket-chip/lrsc-harness")

  chiselMainTest(testArgs, () => Module(new MSHRLRSCHarness()(params))) { c =>
    new MSHRLRSCHarnessTester(c)
  }
}
EOF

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
