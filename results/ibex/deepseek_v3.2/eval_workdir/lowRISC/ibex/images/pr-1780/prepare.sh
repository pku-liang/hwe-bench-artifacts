#!/bin/bash

set -euo pipefail

cd /home/ibex

git checkout 1affeff5278d5b2d84984cd3bf173f72d9f024da
git submodule update --init --recursive

export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y \
  verilator \
  libelf-dev \
  zlib1g-dev \
  python3-dev \
  python3-pip \
  python3-setuptools \
  python3-wheel \
  python3-yaml \
  make \
  g++ \
  gcc \
  flex \
  bison \
  git \
  curl \
  wget \
  ca-certificates

python3 -m pip install -U pip 'setuptools<66.0.0' wheel
python3 -m pip install \
  'git+https://github.com/lowRISC/edalize.git@ot' \
  'git+https://github.com/lowRISC/fusesoc.git@ot' \
  pyyaml \
  mako \
  junit-xml \
  pathlib3x \
  typing-utils \
  gitpython \
  typeguard \
  portalocker \
  hjson \
  'mistletoe>=0.7.2' \
  'premailer<3.9.0'

cat > /etc/profile.d/ibex-tools.sh <<'EOF'
export PATH=/opt/micromamba/envs/ibex/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
EOF

source /etc/profile.d/ibex-tools.sh

git rev-parse HEAD > /tmp/ibex_baseline_commit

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
