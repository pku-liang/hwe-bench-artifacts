#!/bin/bash
set -euo pipefail

cd /home/ibex
git checkout 667fd20d2ede51caececccbcbda3652074424ce2
git submodule sync --recursive
git submodule update --init --recursive

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y \
  git \
  make \
  g++ \
  flex \
  bison \
  libelf-dev \
  zlib1g-dev \
  wget \
  xz-utils

set -a
source ci/vars.env
set +a

mkdir -p /tools/verilator
chmod 777 /tools/verilator
cd /tmp
rm -f "verilator-${VERILATOR_VERSION}.tar.gz"
wget -q "https://storage.googleapis.com/verilator-builds/verilator-${VERILATOR_VERSION}.tar.gz"
tar -C /tools/verilator -xzf "verilator-${VERILATOR_VERSION}.tar.gz"

cat > /etc/profile.d/ibex-tools-path.sh <<EOF
export PATH=/tools/verilator/${VERILATOR_VERSION}/bin:\$PATH
EOF

export PATH="/tools/verilator/${VERILATOR_VERSION}/bin:$PATH"

cd /home/ibex
git rev-parse HEAD > /tmp/ibex_base_commit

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
