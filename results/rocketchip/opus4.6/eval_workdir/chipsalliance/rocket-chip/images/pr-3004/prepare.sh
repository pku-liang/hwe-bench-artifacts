#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"
export ROCKETCHIP_HOME=/home/rocket-chip
export MAKEFLAGS="-j${NUM_JOBS}"
export COURSIER_CACHE="${COURSIER_CACHE:-/tools/coursier}"
export SBT_BOOT_DIR="${SBT_BOOT_DIR:-/tools/sbt/boot}"
export SBT_GLOBAL_BASE="${SBT_GLOBAL_BASE:-/tools/sbt/global}"
export SBT_IVY_HOME="${SBT_IVY_HOME:-/tools/sbt/ivy}"

detect_sbt_version() {
  if [[ -n "${ROCKETCHIP_SBT_VERSION:-}" ]]; then
    echo "$ROCKETCHIP_SBT_VERSION"
    return 0
  fi

  for props in project/build.properties build.properties; do
    if [[ -f "$props" ]]; then
      local version
      version="$(sed -n 's/^[[:space:]]*sbt.version[[:space:]]*=[[:space:]]*//p' "$props" | head -n1 | tr -d ' \t\r\n')"
      if [[ -n "$version" ]]; then
        echo "$version"
        return 0
      fi
    fi
  done

  echo "1.10.7"
}

detect_java_candidates() {
  local sbt_version="$1"

  if [[ -n "${ROCKETCHIP_JAVA_VERSION:-}" ]]; then
    echo "$ROCKETCHIP_JAVA_VERSION"
    return 0
  fi

  if grep -RqsE 'java-version:[[:space:]]*17|temurin[^0-9]*17|openjdk[^0-9]*17|JAVA_HOME_17|--release[[:space:]]+17|sourceCompatibility[^0-9]*17|targetCompatibility[^0-9]*17'       .github/workflows build.sbt project README.md README_GITHUB_ACTIONS.md scripts 2>/dev/null; then
    echo "17 11 8"
    return 0
  fi

  local major="${sbt_version%%.*}"
  if [[ "$major" == "0" ]]; then
    echo "8 11 17"
    return 0
  fi

  if [[ "$(printf '%s\n' "1.8.0" "$sbt_version" | sort -V | head -n1)" == "1.8.0" ]]; then
    echo "17 11 8"
    return 0
  fi

  echo "11 17 8"
}

configure_java_home() {
  local version="$1"
  case "$version" in
    8)
      export JAVA_HOME="$JAVA8_HOME"
      ;;
    11)
      export JAVA_HOME="$JAVA11_HOME"
      ;;
    17)
      export JAVA_HOME="$JAVA17_HOME"
      ;;
    *)
      return 1
      ;;
  esac

  export PATH="$JAVA_HOME/bin:/tools/bin:/tools/verilator/bin:/tools/riscv/bin:/opt/sbt-current/bin:$PATH"
}

detect_sbt_launcher_mode() {
  if [[ -f sbt-launch.jar ]]; then
    echo "repo-sbt-launch.jar"
  else
    echo "system-sbt"
  fi
}

probe_sbt() {
  timeout "${ROCKETCHIP_SBT_PROBE_TIMEOUT:-900}" sbt about >/tmp/rocketchip-sbt-probe.log 2>&1
}

select_java_home() {
  local sbt_version="$1"
  local candidates
  local first=""

  SELECTED_JAVA_VERSION=""
  candidates="$(detect_java_candidates "$sbt_version")"
  for version in $candidates; do
    configure_java_home "$version" || continue
    if [[ -z "$first" ]]; then
      first="$version"
    fi

    if probe_sbt; then
      SELECTED_JAVA_VERSION="$version"
      return 0
    fi

    echo "[WARN] SBT probe failed with Java ${version}; trying the next candidate" >&2
    tail -n 40 /tmp/rocketchip-sbt-probe.log >&2 || true
  done

  if [[ -n "$first" ]]; then
    configure_java_home "$first"
    SELECTED_JAVA_VERSION="$first"
    echo "[WARN] All SBT probes failed; falling back to Java ${first}" >&2
    tail -n 40 /tmp/rocketchip-sbt-probe.log >&2 || true
    return 0
  fi

  echo "[ERROR] Unable to select a Java runtime" >&2
  return 1
}

detect_verilator_version() {
  if [[ -n "${ROCKETCHIP_VERILATOR_VERSION:-}" ]]; then
    echo "$ROCKETCHIP_VERILATOR_VERSION"
    return 0
  fi

  local hinted
  hinted="$(
    grep -RhoE 'verilator[^0-9]*v?([0-9]+\.[0-9]+)'       README.md README_GITHUB_ACTIONS.md Makefrag .github/workflows regression scripts verilator.hash 2>/dev/null       | grep -oE '([0-9]+\.[0-9]+)'       | head -n1 || true
  )"
  if [[ -n "$hinted" ]]; then
    echo "$hinted"
    return 0
  fi

  echo "4.210"
}

install_python_deps() {
  python -m pip install -U pip setuptools wheel

  local installed=0
  for req in requirements.txt python-requirements.txt scripts/requirements.txt; do
    if [[ -f "$req" ]]; then
      echo "[INFO] Installing Python dependencies from $req"
      python -m pip install -r "$req"
      installed=1
    fi
  done

  if [[ "$installed" -eq 0 ]]; then
    python -m pip install -U PyYAML
  fi
}

write_tools_env() {
  local java_version="$1"
  local sbt_version="$2"
  local launcher_mode="$3"
  local verilator_version="$4"

  cat > /etc/rocket_chip_tools_path.sh <<EOF
export NUM_JOBS="${NUM_JOBS}"
export MAKEFLAGS="-j${NUM_JOBS}"
export ROCKETCHIP_HOME=/home/rocket-chip
export JAVA8_HOME=${JAVA8_HOME}
export JAVA11_HOME=${JAVA11_HOME}
export JAVA17_HOME=${JAVA17_HOME}
export JAVA_HOME=/usr/lib/jvm/java-${java_version}-openjdk-amd64
if [[ "${java_version}" == "8" ]]; then
  export JAVA_HOME=${JAVA8_HOME}
fi
export SBT_VERSION=${sbt_version}
export ROCKETCHIP_SBT_LAUNCHER=${launcher_mode}
export RISCV=/tools/riscv
export VERILATOR_ROOT=/tools/verilator
export VERILATOR_BIN=verilator_bin
export ROCKETCHIP_VERILATOR_VERSION=${verilator_version}
export COURSIER_CACHE=/tools/coursier
export SBT_BOOT_DIR=/tools/sbt/boot
export SBT_GLOBAL_BASE=/tools/sbt/global
export SBT_IVY_HOME=/tools/sbt/ivy
for d in /tools/bin /tools/verilator/bin /tools/riscv/bin /opt/sbt-current/bin; do
  if [[ -d "\$d" ]]; then
    export PATH="\$d:\$PATH"
  fi
done
export PATH="\${JAVA_HOME}/bin:\$PATH"
if [[ -d /tools/riscv/lib ]]; then
  export LIBRARY_PATH="/tools/riscv/lib\${LIBRARY_PATH:+:\$LIBRARY_PATH}"
  export LD_LIBRARY_PATH="/tools/riscv/lib\${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}"
fi
if [[ -d /tools/verilator/include ]]; then
  export C_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd\${C_INCLUDE_PATH:+:\$C_INCLUDE_PATH}"
  export CPLUS_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd\${CPLUS_INCLUDE_PATH:+:\$CPLUS_INCLUDE_PATH}"
fi
EOF
}

# Stage 1: checkout base_sha in a clean workspace (+submodules)
cd /home/rocket-chip
git reset --hard
git clean -fdx
git checkout 0ae1233afba0111d5ef960ee0d207416857bf9a1
git submodule sync --recursive || true
git submodule update --init --recursive

# Stage 2: detect the required JDK from build metadata, then validate with SBT
selected_sbt_version="$(detect_sbt_version)"
select_java_home "$selected_sbt_version"
selected_java_version="$SELECTED_JAVA_VERSION"
echo "[INFO] Selected Java ${selected_java_version}: $(java -version 2>&1 | head -n1)"

# Stage 3: detect the required SBT version and ensure the matching launcher path
selected_sbt_launcher="$(detect_sbt_launcher_mode)"
echo "[INFO] Selected SBT ${selected_sbt_version} via ${selected_sbt_launcher}"
timeout "${ROCKETCHIP_SBT_PROBE_TIMEOUT:-900}" sbt about >/tmp/rocketchip-sbt-about.log 2>&1 || true
tail -n 20 /tmp/rocketchip-sbt-about.log || true

# Stage 4: install per-commit dependencies, select Verilator, and persist tool PATH
selected_verilator_version="$(detect_verilator_version)"
selected_verilator_dir="/tools/verilator-v${selected_verilator_version}"
if [[ "$selected_verilator_version" == "4.210" ]]; then
  selected_verilator_dir="/tools/verilator-v4.210"
else
  /usr/local/bin/install-verilator-version "$selected_verilator_version" "$selected_verilator_dir"
fi
ln -sfn "$selected_verilator_dir" /tools/verilator
if [[ -d /tools/verilator/share/verilator/include ]]; then
  ln -sfn /tools/verilator/share/verilator/include /tools/verilator/include
fi

/usr/local/bin/install-riscv-toolchain /tools/riscv
install_python_deps
write_tools_env "$selected_java_version" "$selected_sbt_version" "$selected_sbt_launcher" "$selected_verilator_version"
if ! grep -q "/etc/rocket_chip_tools_path.sh" /etc/rocket_chip_bash_env; then
  echo "source /etc/rocket_chip_tools_path.sh" >> /etc/rocket_chip_bash_env
fi
source /etc/rocket_chip_tools_path.sh

echo "[INFO] SBT ready: $(sbt --script-version 2>/dev/null || echo "launcher-managed")"
echo "[INFO] Verilator ready: $(verilator --version | head -n1)"
echo "[INFO] Toolchain ready: $(riscv64-unknown-elf-gcc --version 2>/dev/null | head -n1 || riscv-none-elf-gcc --version | head -n1)"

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
