#!/bin/bash
set -Eeuo pipefail

WORKDIR="/home/xiangshan"
TIMEOUT_SECS=900
SETUP_LOG="/home/xiangshan/pr2246_setup.log"
BUG_RE='\[WARN\] Signal \|(logTimestamp|XSPERF_CLEAN|XSPERF_DUMP)\| has multiple sinks'
PASS_RE='^clientBits:'

MINIMAL_TEST="fpga_platform_private_l2_db_gating"
MINIMAL_RUN_LOG="/home/xiangshan/pr2246_minimal_probe_output.log"
MINIMAL_TARGET_DIR="build/pr2246-minimal-probe"
MINIMAL_PROBE_SRC="src/test/scala/top/PR2246MinimalProbe.scala"

BYPASS_TEST="fpga_platform_private_l2_bypass_configs"
BYPASS_RUN_LOG="/home/xiangshan/pr2246_bypass_probe_output.log"
BYPASS_TARGET_DIR="build/pr2246-bypass-probe"
BYPASS_PROBE_SRC="src/test/scala/top/PR2246BypassProbe.scala"

results_emitted=0

emit_fail_results() {
  local rc="$1"

  if (( results_emitted )); then
    exit "$rc"
  fi

  results_emitted=1
  if [[ -s "$SETUP_LOG" ]]; then
    cat "$SETUP_LOG"
  fi

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $MINIMAL_TEST ... FAIL"
  echo "TEST: $BYPASS_TEST ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "$rc"
}

on_error() {
  local rc="$?"
  echo "pr2246 setup failed with status $rc at line ${BASH_LINENO[0]}" >&2
  emit_fail_results "$rc"
}

trap on_error ERR

stop_pid() {
  local pid="$1"
  if kill -0 "$pid" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
    sleep 1
  fi
  if kill -0 "$pid" 2>/dev/null; then
    kill -9 "$pid" 2>/dev/null || true
  fi
  wait "$pid" 2>/dev/null || true
}

patch_gitlink_sha() {
  local path="$1"
  local patch_file

  for patch_file in /home/fix.patch; do
    if [[ -s "$patch_file" ]]; then
      awk -v path="$path" '
        $0 == "diff --git a/" path " b/" path { in_target = 1; next }
        /^diff --git / { in_target = 0 }
        in_target && /^\+Subproject commit [0-9a-f]+$/ { print $3; exit }
      ' "$patch_file"
      return 0
    fi
  done
}

sync_submodules_to_gitlinks() {
  local path="coupledL2"
  local url
  local sha
  local patch_sha
  local current_sha

  : > "$SETUP_LOG"
  git submodule sync --recursive >>"$SETUP_LOG" 2>&1
  url="$(git config -f .gitmodules --get submodule.${path}.url)"
  sha="$(git ls-files -s "$path" | awk '{print $2}')"
  patch_sha="$(patch_gitlink_sha "$path")"

  if [[ -n "$patch_sha" ]] && ! git diff --quiet -- .; then
    sha="$patch_sha"
  fi

  if [[ -z "$url" || -z "$sha" ]]; then
    echo "Unable to resolve $path submodule metadata" >>"$SETUP_LOG"
    return 1
  fi

  current_sha=""
  if [[ -d "$path/.git" || -f "$path/.git" ]]; then
    current_sha="$(git -C "$path" rev-parse HEAD 2>/dev/null || true)"
  fi

  if [[ "$current_sha" != "$sha" ]]; then
    if [[ -d "$path/.git" || -f "$path/.git" ]]; then
      git -C "$path" fetch origin >>"$SETUP_LOG" 2>&1 || true
      git -C "$path" checkout "$sha" >>"$SETUP_LOG" 2>&1
    else
      rm -rf "$path"
      git clone "$url" "$path" >>"$SETUP_LOG" 2>&1
      git -C "$path" checkout "$sha" >>"$SETUP_LOG" 2>&1
    fi
  fi

  git -C "$path" submodule update --init --recursive >>"$SETUP_LOG" 2>&1
}

write_minimal_probe() {
  mkdir -p "$(dirname "$MINIMAL_PROBE_SRC")"
  cat > "$MINIMAL_PROBE_SRC" <<'PROBE_EOF'
package top

import chisel3.stage.{ChiselGeneratorAnnotation, ChiselStage}
import freechips.rocketchip.diplomacy.{DisableMonitors, LazyModule}
import utility.{ChiselDB, Constantin}
import xiangshan.DebugOptionsKey

object PR2246MinimalProbe extends App {
  override def main(args: Array[String]): Unit = {
    val (config, firrtlOpts, _, _) = ArgParser.parse(args)
    val envInFPGA = config(DebugOptionsKey).FPGAPlatform
    val enableChiselDB = config(DebugOptionsKey).EnableChiselDB
    val enableConstantin = config(DebugOptionsKey).EnableConstantin

    Constantin.init(enableConstantin && !envInFPGA)
    ChiselDB.init(enableChiselDB && !envInFPGA)

    val soc = DisableMonitors(p => LazyModule(new XSTop()(p)))(config)
    (new ChiselStage).execute(firrtlOpts, Seq(ChiselGeneratorAnnotation(() => soc.module)))
  }
}
PROBE_EOF
}

write_bypass_probe() {
  mkdir -p "$(dirname "$BYPASS_PROBE_SRC")"
  cat > "$BYPASS_PROBE_SRC" <<'PROBE_EOF'
package top

import chipsalliance.rocketchip.config.Config
import chisel3.stage.{ChiselGeneratorAnnotation, ChiselStage}
import freechips.rocketchip.diplomacy.{DisableMonitors, LazyModule}
import utility.{ChiselDB, Constantin}
import xiangshan._
import utils._
import system._
import xiangshan.frontend.icache.ICacheParameters
import xiangshan.backend.dispatch.DispatchParameters
import xiangshan.backend.exu.ExuParameters
import xiangshan.cache.DCacheParameters
import xiangshan.cache.mmu.{L2TLBParameters, TLBParameters}
import huancun._
import coupledL2._

class PR2246BypassConfig(n: Int = 1) extends Config(
  new BaseConfig(n).alter((site, here, up) => {
    case DebugOptionsKey => up(DebugOptionsKey).copy(FPGAPlatform = true)
    case XSTileKey => up(XSTileKey).map(
      _.copy(
        DecodeWidth = 2,
        RenameWidth = 2,
        CommitWidth = 2,
        FetchWidth = 4,
        IssQueSize = 8,
        NRPhyRegs = 64,
        VirtualLoadQueueSize = 16,
        LoadQueueRARSize = 16,
        LoadQueueRAWSize = 12,
        LoadQueueReplaySize = 8,
        LoadUncacheBufferSize = 8,
        LoadQueueNWriteBanks = 4,
        RollbackGroupSize = 8,
        StoreQueueSize = 12,
        StoreQueueNWriteBanks = 4,
        StoreQueueForwardWithMask = true,
        RobSize = 32,
        FtqSize = 8,
        IBufSize = 16,
        StoreBufferSize = 4,
        StoreBufferThreshold = 3,
        dpParams = DispatchParameters(
          IntDqSize = 12,
          FpDqSize = 12,
          LsDqSize = 12,
          IntDqDeqWidth = 4,
          FpDqDeqWidth = 4,
          LsDqDeqWidth = 4
        ),
        exuParameters = ExuParameters(
          JmpCnt = 1,
          AluCnt = 2,
          MulCnt = 0,
          MduCnt = 1,
          FmacCnt = 1,
          FmiscCnt = 1,
          FmiscDivSqrtCnt = 0,
          LduCnt = 2,
          StuCnt = 2
        ),
        icacheParameters = ICacheParameters(
          nSets = 64,
          tagECC = Some("parity"),
          dataECC = Some("parity"),
          replacer = Some("setplru"),
          nMissEntries = 2,
          nReleaseEntries = 1,
          nProbeEntries = 2,
          nPrefetchEntries = 2,
          nPrefBufferEntries = 32,
          hasPrefetch = true
        ),
        dcacheParametersOpt = Some(DCacheParameters(
          nSets = 64,
          nWays = 8,
          tagECC = Some("secded"),
          dataECC = Some("secded"),
          replacer = Some("setplru"),
          nMissEntries = 4,
          nProbeEntries = 4,
          nReleaseEntries = 8
        )),
        EnableBPD = false,
        EnableLoop = false,
        itlbParameters = TLBParameters(
          name = "itlb",
          fetchi = true,
          useDmode = false,
          normalReplacer = Some("plru"),
          superReplacer = Some("plru"),
          normalNWays = 4,
          normalNSets = 1,
          superNWays = 2
        ),
        ldtlbParameters = TLBParameters(
          name = "ldtlb",
          normalNSets = 16,
          normalNWays = 1,
          normalAssociative = "sa",
          normalReplacer = Some("setplru"),
          superNWays = 4,
          normalAsVictim = true,
          partialStaticPMP = true,
          outsideRecvFlush = true,
          outReplace = false
        ),
        sttlbParameters = TLBParameters(
          name = "sttlb",
          normalNSets = 16,
          normalNWays = 1,
          normalAssociative = "sa",
          normalReplacer = Some("setplru"),
          normalAsVictim = true,
          superNWays = 4,
          partialStaticPMP = true,
          outsideRecvFlush = true,
          outReplace = false
        ),
        pftlbParameters = TLBParameters(
          name = "pftlb",
          normalNSets = 16,
          normalNWays = 1,
          normalAssociative = "sa",
          normalReplacer = Some("setplru"),
          normalAsVictim = true,
          superNWays = 4,
          partialStaticPMP = true,
          outsideRecvFlush = true,
          outReplace = false
        ),
        btlbParameters = TLBParameters(
          name = "btlb",
          normalNSets = 1,
          normalNWays = 8,
          superNWays = 2
        ),
        l2tlbParameters = L2TLBParameters(
          l1Size = 4,
          l2nSets = 4,
          l2nWays = 4,
          l3nSets = 4,
          l3nWays = 8,
          spSize = 2
        ),
        L2CacheParamsOpt = Some(L2Param(
          name = "L2",
          ways = 8,
          sets = 128,
          echoField = Seq(huancun.DirtyField()),
          prefetch = None
        )),
        L2NBanks = 2,
        prefetcher = None
      )
    )
    case SoCParamsKey =>
      val tiles = site(XSTileKey)
      up(SoCParamsKey).copy(
        L3CacheParamsOpt = Some(up(SoCParamsKey).L3CacheParamsOpt.get.copy(
          sets = 1024,
          inclusive = false,
          clientCaches = tiles.map { core =>
            val clientDirBytes = tiles.map { t =>
              t.L2NBanks * t.L2CacheParamsOpt.map(_.toCacheParams.capacity).getOrElse(0)
            }.sum
            val l2params = core.L2CacheParamsOpt.get.toCacheParams
            l2params.copy(sets = 2 * clientDirBytes / core.L2NBanks / l2params.ways / 64)
          },
          simulation = !site(DebugOptionsKey).FPGAPlatform
        )),
        L3NBanks = 1
      )
  })
)

object PR2246BypassProbe extends App {
  override def main(args: Array[String]): Unit = {
    val (_, firrtlOpts, _, _) = ArgParser.parse(args)
    val config = new PR2246BypassConfig
    val envInFPGA = config(DebugOptionsKey).FPGAPlatform
    val enableChiselDB = config(DebugOptionsKey).EnableChiselDB
    val enableConstantin = config(DebugOptionsKey).EnableConstantin

    Constantin.init(enableConstantin && !envInFPGA)
    ChiselDB.init(enableChiselDB && !envInFPGA)

    val soc = DisableMonitors(p => LazyModule(new XSTop()(p)))(config)
    (new ChiselStage).execute(firrtlOpts, Seq(ChiselGeneratorAnnotation(() => soc.module)))
  }
}
PROBE_EOF
}

run_probe() {
  local test_name="$1"
  local run_log="$2"
  local target_dir="$3"
  shift 3

  rm -rf "$target_dir"
  : > "$run_log"

  stdbuf -oL -eL "$@" >"$run_log" 2>&1 &
  local pid=$!
  local timed_out=0
  local bug_seen=0
  local pass_seen=0
  local deadline=$((SECONDS + TIMEOUT_SECS))

  while kill -0 "$pid" 2>/dev/null; do
    if grep -Eq "$BUG_RE" "$run_log"; then
      bug_seen=1
      stop_pid "$pid"
      break
    fi

    if grep -q "$PASS_RE" "$run_log"; then
      pass_seen=1
      stop_pid "$pid"
      break
    fi

    if (( SECONDS >= deadline )); then
      timed_out=1
      stop_pid "$pid"
      break
    fi

    sleep 2
  done

  local run_rc
  if wait "$pid"; then
    run_rc=0
  else
    run_rc=$?
  fi

  cat "$run_log"

  if (( timed_out )); then
    echo "TEST: $test_name ... FAIL"
    return 124
  fi

  if (( bug_seen )) || grep -Eq "$BUG_RE" "$run_log"; then
    echo "TEST: $test_name ... FAIL"
    return 1
  fi

  if (( pass_seen )) || grep -q "$PASS_RE" "$run_log"; then
    echo "TEST: $test_name ... PASS"
    return 0
  fi

  if (( run_rc != 0 )); then
    echo "TEST: $test_name ... FAIL"
    return "$run_rc"
  fi

  echo "TEST: $test_name ... FAIL"
  return 1
}

cd "$WORKDIR"
export MILL_VERSION="$(tr -d ' \t\r\n' < .mill-version)"
export JAVA_HOME="${JAVA_HOME:-/usr/lib/jvm/java-11-openjdk-amd64}"

sync_submodules_to_gitlinks

write_minimal_probe
write_bypass_probe

minimal_status=0
bypass_status=0

run_probe \
  "$MINIMAL_TEST" \
  "$MINIMAL_RUN_LOG" \
  "$MINIMAL_TARGET_DIR" \
  mill -i XiangShan.test.runMain top.PR2246MinimalProbe \
    --config MinimalConfig \
    --fpga-platform \
    -td "$MINIMAL_TARGET_DIR" || minimal_status=$?

run_probe \
  "$BYPASS_TEST" \
  "$BYPASS_RUN_LOG" \
  "$BYPASS_TARGET_DIR" \
  mill -i XiangShan.test.runMain top.PR2246BypassProbe \
    -td "$BYPASS_TARGET_DIR" || bypass_status=$?

if [[ -s "$SETUP_LOG" ]]; then
  cat "$SETUP_LOG"
fi

results_emitted=1
echo "HWE_BENCH_RESULTS_START"
if (( minimal_status == 0 && bypass_status == 0 )); then
  echo "TEST: $MINIMAL_TEST ... PASS"
  echo "TEST: $BYPASS_TEST ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

if (( minimal_status != 0 )); then
  echo "TEST: $MINIMAL_TEST ... FAIL"
else
  echo "TEST: $MINIMAL_TEST ... PASS"
fi

if (( bypass_status != 0 )); then
  echo "TEST: $BYPASS_TEST ... FAIL"
else
  echo "TEST: $BYPASS_TEST ... PASS"
fi

echo "HWE_BENCH_RESULTS_END"
exit 1
