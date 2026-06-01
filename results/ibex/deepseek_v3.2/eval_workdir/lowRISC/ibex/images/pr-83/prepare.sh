#!/bin/bash
set -e

# Stage 1: checkout the baseline that matches fix.patch.
cd /home/ibex
git reset --hard
git clean -fdx
git checkout 826da1522f424036a5170bf46fd4997f0156339d
git submodule update --init --recursive

# Stage 2: install toolchains (default flow with fallback).
export DEBIAN_FRONTEND=noninteractive

install_ok=0
if [[ -f ci/install-build-deps.sh ]]; then
  echo "[INFO] Installing toolchains via ci/install-build-deps.sh"

  if [[ -f ci/vars.env ]]; then
    echo "[INFO] Loading tool versions from ci/vars.env"
    set -a
    # shellcheck source=/dev/null
    source ci/vars.env
    set +a
  elif [[ -f ci/vars.yml || -f ci/vars.yaml ]]; then
    echo "[INFO] Loading tool versions from ci/vars.yml"
    /usr/bin/python3 - <<'PY' > /tmp/ibex_vars.sh
import os
import shlex
import yaml

path = "ci/vars.yml"
if not os.path.exists(path):
    path = "ci/vars.yaml"

with open(path, "r", encoding="utf-8") as f:
    data = yaml.safe_load(f) or {}

if not isinstance(data, dict):
    raise SystemExit(f"Unexpected YAML structure in {path}: {type(data).__name__}")

vars_dict = data
if isinstance(data.get("variables"), dict):
    vars_dict = data["variables"]

for key, value in vars_dict.items():
    if isinstance(value, (str, int, float)) and key.isidentifier():
        print(f"export {key}={shlex.quote(str(value))}")
PY
    set -a
    # shellcheck source=/dev/null
    source /tmp/ibex_vars.sh
    set +a
  else
    echo "[WARN] No ci/vars.env or ci/vars.yml found; running install script without explicit version vars"
  fi

  chmod +x ci/install-build-deps.sh
  set +e
  bash ci/install-build-deps.sh
  rc=$?
  set -e
  if [[ $rc -eq 0 ]]; then
    install_ok=1
  else
    echo "[WARN] ci/install-build-deps.sh failed (rc=$rc) on this OS; will try fallback installer"
  fi
else
  echo "[WARN] ci/install-build-deps.sh not found at 826da1522f424036a5170bf46fd4997f0156339d; will use fallback installer"
fi

if [[ $install_ok -ne 1 ]]; then
  echo "[INFO] Fallback toolchain install: minimal deps for Verilator + fusesoc flows"
  apt-get update
  apt-get install -y --no-install-recommends pkg-config
  rm -rf /var/lib/apt/lists/*

  if [[ -n "${VERILATOR_VERSION:-}" ]]; then
    echo "[INFO] Installing Verilator ${VERILATOR_VERSION} (prebuilt)"
    mkdir -p /tools/verilator
    verilator_tag="${VERILATOR_VERSION:-v4.210}"
    if [[ "$verilator_tag" != v* ]]; then
      verilator_tag="v${verilator_tag}"
    fi
    min_verilator_tag="v4.210"
    if [[ "$(printf '%s\n' "${verilator_tag#v}" "${min_verilator_tag#v}" | sort -V | tail -n1)" == "${min_verilator_tag#v}" ]]; then
      verilator_tag="${min_verilator_tag}"
    fi
    curl -fLs -o /tmp/verilator.tar.gz \
      "https://storage.googleapis.com/verilator-builds/verilator-${verilator_tag}.tar.gz"
    tar -C /tools/verilator -xzf /tmp/verilator.tar.gz
    ln -sfn "/tools/verilator/${verilator_tag}" /tools/verilator/current
    if [[ -n "${VERILATOR_VERSION:-}" && "$verilator_tag" != "${VERILATOR_VERSION}" ]]; then
      ln -sfn "/tools/verilator/${verilator_tag}" "/tools/verilator/${VERILATOR_VERSION}"
    fi
    verilated_cpp="/tools/verilator/${verilator_tag}/share/verilator/include/verilated.cpp"
    if [[ -f "$verilated_cpp" ]] && ! grep -q '^#include <limits>$' "$verilated_cpp"; then
      echo "[INFO] Patching verilator include for Ubuntu 22.04 compatibility: $verilated_cpp"
      sed -i '/^#include <sstream>$/a #include <limits>' "$verilated_cpp"
    fi
  else
    echo "[INFO] Installing Verilator via apt (no VERILATOR_VERSION set)"
    apt-get update
    apt-get install -y --no-install-recommends verilator
    rm -rf /var/lib/apt/lists/*
  fi

  python -m pip install -U pip
  if [[ -f python-requirements.txt ]]; then
    echo "[INFO] Installing Python deps from python-requirements.txt (filtered)"
    grep -v -E '^\s*-r\s+vendor/google_riscv-dv/requirements\.txt\s*$' \
      python-requirements.txt > /tmp/ibex_python_requirements.txt
    python -m pip install -r /tmp/ibex_python_requirements.txt
  else
    python -m pip install -U fusesoc edalize mako
  fi

  mkdir -p /tools/riscv
  curl -Ls -o /tmp/rv32-toolchain.tar.xz \
    https://github.com/lowRISC/lowrisc-toolchains/releases/download/20220210-1/lowrisc-toolchain-gcc-rv32imcb-20220210-1.tar.xz
  tar -C /tools/riscv -xf /tmp/rv32-toolchain.tar.xz --strip-components=1
fi

# Stage 3: persist /tools PATH (verilator/riscv/verible, etc.)
if [[ -n "${VERILATOR_VERSION:-}" && -d "/tools/verilator/${VERILATOR_VERSION}/bin" ]]; then
  ln -sfn "/tools/verilator/${VERILATOR_VERSION}" /tools/verilator/current
fi

cat > /etc/ibex_tools_path.sh <<'EOF'
for d in /tools/riscv-isa-sim/bin /tools/verilator/current/bin /tools/verible/bin /tools/riscv/bin; do
  [ -d "$d" ] && export PATH="$d:$PATH"
done
EOF

if ! grep -q "/etc/ibex_tools_path.sh" /etc/ibex_bash_env; then
  echo "source /etc/ibex_tools_path.sh" >> /etc/ibex_bash_env
fi

# Stage 4: apply PATH for current shell
source /etc/ibex_tools_path.sh

# Stage 5: truncate git history to prevent leakage
cd /home/ibex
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
git rev-parse HEAD > /home/ibex_base_commit.txt
echo "[INFO] Baseline commit: $(cat /home/ibex_base_commit.txt)"

echo "[INFO] Environment preparation complete"
