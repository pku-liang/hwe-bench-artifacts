#!/bin/bash
set -euo pipefail

cd /home/ibex

git checkout 94c87ba987f9db6e1cd4dbb3a2605da83bd67ad8
git submodule update --init --recursive

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y \
  curl \
  device-tree-compiler \
  python3 \
  python3-pip \
  python3-setuptools \
  python3-wheel \
  python3-yaml \
  python3-dev \
  srecord \
  zlib1g-dev \
  git \
  make \
  autoconf \
  g++ \
  flex \
  bison \
  libelf-dev \
  clang-format \
  wget \
  xz-utils \
  libcairo2-dev \
  libsystemc \
  libsystemc-dev \
  verilator

python3 -m pip install -U pip "setuptools<66.0.0"
python3 -m pip install -r python-requirements.txt

mkdir -p /home/ibex/.git/.tools/riscv build/toolchain
curl -Ls -o build/toolchain/rv32-toolchain.tar.xz \
  https://github.com/lowRISC/lowrisc-toolchains/releases/download/20200904-1/lowrisc-toolchain-gcc-rv32imcb-20200904-1.tar.xz
tar -C /home/ibex/.git/.tools/riscv -xf build/toolchain/rv32-toolchain.tar.xz --strip-components=1

cat > /home/ibex/.git/.ibex_env.sh <<'EOF'
export PATH=/home/ibex/.git/.tools/riscv/bin:$PATH
EOF

source /home/ibex/.git/.ibex_env.sh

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
