#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"
export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan

detect_mill_version() {
  if [[ -n "${XSHAN_MILL_VERSION:-}" ]]; then
    echo "$XSHAN_MILL_VERSION"
    return 0
  fi

  if [[ -f .mill-version ]]; then
    local version
    version="$(tr -d ' \t\r\n' < .mill-version)"
    if [[ -n "$version" ]]; then
      echo "$version"
      return 0
    fi
  fi

  if [[ -f build.mill ]]; then
    echo "0.12.15"
    return 0
  fi

  if [[ -f build.sc ]]; then
    if grep -q "chiselModule\." Makefile build.sc 2>/dev/null; then
      echo "0.7.4"
    else
      echo "0.11.8"
    fi
    return 0
  fi

  echo "0.12.15"
}

detect_java_version() {
  if [[ -n "${XSHAN_JAVA_VERSION:-}" ]]; then
    echo "$XSHAN_JAVA_VERSION"
    return 0
  fi

  if grep -RqsE "java-version:[[:space:]]*['\"]?17|temurin[^0-9]*17|openjdk[^0-9]*17|JAVA_HOME_17|--release[[:space:]]+17|sourceCompatibility[^0-9]*17|targetCompatibility[^0-9]*17" \
    .github/workflows build.mill build.sc project Makefile README.md Dockerfile 2>/dev/null; then
    echo "17"
    return 0
  fi

  echo "11"
}

detect_verilator_version() {
  if [[ -n "${XSHAN_VERILATOR_VERSION:-}" ]]; then
    echo "$XSHAN_VERILATOR_VERSION"
    return 0
  fi

  local hinted
  hinted="$(
    grep -RhoE 'verilator[^0-9]*v?([0-9]+\.[0-9]+)' Dockerfile Makefile README.md .github/workflows scripts 2>/dev/null \
      | grep -oE '([0-9]+\.[0-9]+)' \
      | head -n1 || true
  )"
  if [[ -n "$hinted" ]]; then
    echo "$hinted"
    return 0
  fi

  if [[ -f build.mill ]]; then
    echo "5.008"
    return 0
  fi

  echo "4.210"
}

setup_nemu_home() {
  if [[ -n "${XSHAN_NEMU_HOME:-}" && -f "${XSHAN_NEMU_HOME}/build/riscv64-nemu-interpreter-so" ]]; then
    echo "$XSHAN_NEMU_HOME"
    return 0
  fi

  local shim="/tools/nemu-shim"
  mkdir -p "$shim/build"

  if [[ -f /home/xiangshan/ready-to-run/riscv64-nemu-interpreter-so ]]; then
    ln -sfn /home/xiangshan/ready-to-run/riscv64-nemu-interpreter-so "$shim/build/riscv64-nemu-interpreter-so"
  fi
  if [[ -f /home/xiangshan/ready-to-run/riscv64-nemu-interpreter-dual-so ]]; then
    ln -sfn /home/xiangshan/ready-to-run/riscv64-nemu-interpreter-dual-so "$shim/build/riscv64-nemu-interpreter-dual-so"
  fi

  if [[ ! -f "$shim/Makefile" ]]; then
    cat > "$shim/Makefile" <<'EOF'
all:
	@echo "NEMU shim: provide XSHAN_NEMU_HOME or rely on ready-to-run/*.so" >&2
	@exit 1

build/riscv64-nemu-interpreter-so:
	@echo "NEMU shim: missing build/riscv64-nemu-interpreter-so" >&2
	@exit 1

build/riscv64-nemu-interpreter-dual-so:
	@echo "NEMU shim: missing build/riscv64-nemu-interpreter-dual-so" >&2
	@exit 1
EOF
  fi

  echo "$shim"
}

install_python_deps() {
  python -m pip install -U pip setuptools wheel

  local installed=0
  for req in requirements.txt scripts/requirements.txt scripts/xspdb/requirements.txt; do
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

prefetch_repo_deps() {
  if grep -qE '^[[:space:]]*deps:' Makefile 2>/dev/null; then
    echo "[INFO] Warming repository dependencies via make deps"
    make deps MILL_OUTPUT_DIR=/tmp/.mill-out
  fi
}

write_tools_env() {
  local java_version="$1"
  local mill_version="$2"
  local nemu_home="$3"

  cat > /etc/xiangshan_tools_path.sh <<EOF
export NUM_JOBS="${NUM_JOBS}"
export MAKEFLAGS="-j${NUM_JOBS}"
export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA11_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export JAVA17_HOME=/usr/lib/jvm/java-17-openjdk-amd64
export JAVA_HOME=/usr/lib/jvm/java-${java_version}-openjdk-amd64
export MILL_VERSION=${mill_version}
export RISCV_HOME=/tools/riscv
export NEMU_HOME=${nemu_home}
export VERILATOR_ROOT=/tools/verilator
export VERILATOR_BIN=verilator_bin
for d in /tools/bin /tools/mill/bin /tools/verilator/bin /tools/riscv/bin; do
  if [[ -d "\$d" ]]; then
    export PATH="\$d:\$PATH"
  fi
done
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

rewrite_gitmodules_urls() {
  find . -name .gitmodules -type f -print0 | while IFS= read -r -d '' gitmodules; do
    sed -i \
      -e 's|git://github.com/|https://github.com/|g' \
      -e 's|git@github.com:|https://github.com/|g' \
      "$gitmodules"
  done
}

update_submodules() {
  local attempt

  rewrite_gitmodules_urls
  git submodule sync --recursive || true
  git submodule update --init --jobs "${NUM_JOBS}"

  for attempt in 1 2 3; do
    rewrite_gitmodules_urls
    git submodule sync --recursive || true
    if git submodule update --init --recursive --jobs "${NUM_JOBS}"; then
      return 0
    fi
    echo "[WARN] Recursive submodule update failed, retrying (${attempt}/3)"
  done

  return 1
}

# Stage 1: checkout base_sha in a clean workspace (+submodules)
cd /home/xiangshan
git config --global url."https://github.com/".insteadOf git://github.com/
git config --global url."https://github.com/".insteadOf git@github.com:
git reset --hard
git clean -fdx
git checkout eb1953df20d0959a55f27a52b792849b9d3f849f
update_submodules

# Stage 2: detect and select the required Mill + Java toolchain
selected_mill_version="$(detect_mill_version)"
selected_java_version="$(detect_java_version)"
if [[ "$selected_java_version" == "17" ]]; then
  export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
else
  export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
fi
export PATH="$JAVA_HOME/bin:/tools/bin:/tools/mill/bin:$PATH"

/usr/local/bin/install-mill-version "$selected_mill_version"
export MILL_VERSION="$selected_mill_version"
echo "[INFO] Selected Mill ${selected_mill_version}"
echo "[INFO] Selected Java ${selected_java_version}: $(java -version 2>&1 | head -n1)"
mill -i --version

# Stage 3: detect and select the required Verilator
selected_verilator_version="$(detect_verilator_version)"
selected_verilator_dir="/tools/verilator-v${selected_verilator_version}"
/usr/local/bin/install-verilator-version "$selected_verilator_version" "$selected_verilator_dir"
ln -sfn "$selected_verilator_dir" /tools/verilator
if [[ -d /tools/verilator/share/verilator/include ]]; then
  ln -sfn /tools/verilator/share/verilator/include /tools/verilator/include
fi

selected_nemu_home="$(setup_nemu_home)"
write_tools_env "$selected_java_version" "$selected_mill_version" "$selected_nemu_home"
if ! grep -q "/etc/xiangshan_tools_path.sh" /etc/xiangshan_bash_env; then
  echo "source /etc/xiangshan_tools_path.sh" >> /etc/xiangshan_bash_env
fi
source /etc/xiangshan_tools_path.sh
echo "[INFO] Selected Verilator: $(verilator --version | head -n1)"

# Stage 4: install per-commit runtime dependencies and persist tool PATH
/usr/local/bin/install-riscv-toolchain /tools/riscv
source /etc/xiangshan_tools_path.sh
install_python_deps
prefetch_repo_deps
echo "[INFO] RISC-V toolchain: $(riscv64-unknown-elf-gcc --version 2>/dev/null | head -n1 || riscv-none-elf-gcc --version | head -n1)"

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
