#!/bin/bash
set -euo pipefail

cd /home/ibex

git checkout e70add7228dc9b82c724078475e44e467808175d
git submodule sync --recursive
git submodule update --init --recursive

export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y \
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
  curl \
  libcairo2-dev \
  pkg-config

python3 -m pip install -U pip "setuptools<66.0.0"
python3 -m pip install -r python-requirements.txt

mkdir -p /tools/verilator /tools/riscv

if [ ! -x /tools/verilator/v4.210/bin/verilator ]; then
  wget -q https://storage.googleapis.com/verilator-builds/verilator-v4.210.tar.gz -O /tmp/verilator-v4.210.tar.gz
  tar -C /tools/verilator -xzf /tmp/verilator-v4.210.tar.gz
fi

if [ ! -x /tools/riscv/bin/riscv32-unknown-elf-gcc ]; then
  curl -Ls -o /tmp/rv32-toolchain.tar.xz \
    https://github.com/lowRISC/lowrisc-toolchains/releases/download/20220210-1/lowrisc-toolchain-gcc-rv32imcb-20220210-1.tar.xz
  tar -C /tools/riscv -xf /tmp/rv32-toolchain.tar.xz --strip-components=1
fi

cat > /etc/profile.d/ibex-tools.sh <<'EOF'
export PATH=/tools/verilator/v4.210/bin:/tools/riscv/bin:$PATH
EOF
chmod +x /etc/profile.d/ibex-tools.sh

export PATH=/tools/verilator/v4.210/bin:/tools/riscv/bin:$PATH

command -v fusesoc
command -v verilator
command -v riscv32-unknown-elf-gcc

git rev-parse HEAD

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
