#!/bin/bash
set -euo pipefail

cd /home/ibex

git checkout -f 23806e2ad7d0d6fab429ae227d9a45cbd42f0fb3
git submodule update --init --recursive

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y \
  git \
  make \
  gcc \
  g++ \
  pkg-config \
  libelf-dev \
  srecord \
  python3-pip \
  python3-setuptools \
  python3-wheel \
  python3-yaml \
  python3-dev \
  flex \
  bison \
  device-tree-compiler \
  verilator \
  gcc-riscv64-unknown-elf \
  binutils-riscv64-unknown-elf

python3 -m pip install --upgrade pip setuptools wheel
python3 -m pip install -r python-requirements.txt

cat > /etc/profile.d/ibex-path.sh <<'EOF'
export PATH=/opt/micromamba/envs/ibex/bin:$PATH
EOF
chmod 0644 /etc/profile.d/ibex-path.sh
export PATH=/opt/micromamba/envs/ibex/bin:$PATH

git rev-parse HEAD | tee /tmp/ibex_baseline_commit.txt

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
