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

detect_sbt_launcher_mode() {
  if [[ -f sbt-launch.jar ]]; then
    echo "repo-sbt-launch.jar"
  else
    echo "system-sbt"
  fi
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
  local sbt_version="$1"
  local launcher_mode="$2"

  cat > /etc/rocket_chip_tools_path.sh <<EOF
export NUM_JOBS="${NUM_JOBS}"
export MAKEFLAGS="-j${NUM_JOBS}"
export ROCKETCHIP_HOME=/home/rocket-chip
export JAVA8_HOME=/opt/jdk8
export JAVA11_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export JAVA17_HOME=/usr/lib/jvm/java-17-openjdk-amd64
export JAVA_HOME=/opt/jdk8
export SBT_VERSION=${sbt_version}
export ROCKETCHIP_SBT_LAUNCHER=${launcher_mode}
export RISCV=/tools/riscv
export VERILATOR_ROOT=/tools/verilator
export VERILATOR_BIN=verilator_bin
export ROCKETCHIP_VERILATOR_VERSION=4.210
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

cd /home/rocket-chip
git reset --hard
git clean -fdx
git checkout 5d0e853e129d0fb29a4511381c3caa30affcf96c
git submodule sync --recursive || true

# This reproducer only needs the Scala/FIRRTL submodules. The historical
# recursive riscv-tools/torture trees contain dead anonymous URLs.
rm -rf chisel3 firrtl hardfloat riscv-tools torture
git submodule update --init chisel3 firrtl hardfloat

selected_sbt_version="$(detect_sbt_version)"
selected_sbt_launcher="$(detect_sbt_launcher_mode)"

/usr/local/bin/install-verilator-version 4.210 /tools/verilator-v4.210
ln -sfn /tools/verilator-v4.210 /tools/verilator
if [[ -d /tools/verilator/share/verilator/include ]]; then
  ln -sfn /tools/verilator/share/verilator/include /tools/verilator/include
fi

/usr/local/bin/install-riscv-toolchain /tools/riscv
install_python_deps
write_tools_env "$selected_sbt_version" "$selected_sbt_launcher"
if ! grep -q "/etc/rocket_chip_tools_path.sh" /etc/rocket_chip_bash_env; then
  echo "source /etc/rocket_chip_tools_path.sh" >> /etc/rocket_chip_bash_env
fi
source /etc/rocket_chip_tools_path.sh

echo "[INFO] Selected Java 8: $(java -version 2>&1 | head -n1)"
echo "[INFO] Selected SBT ${selected_sbt_version} via ${selected_sbt_launcher}"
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
