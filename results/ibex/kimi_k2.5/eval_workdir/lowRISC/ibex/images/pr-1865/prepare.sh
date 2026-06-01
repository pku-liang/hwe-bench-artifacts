#!/bin/bash
set -euo pipefail

cd /home/ibex

git checkout -f f385d4d6b1d1a2455baf0bec7cc77d3073c37cff
git submodule sync --recursive
git submodule update --init --recursive

mkdir -p /tools/verilator
if [ ! -x /tools/verilator/v4.210/bin/verilator ]; then
  cd /tmp
  curl -L -o verilator-v4.210.tar.gz https://storage.googleapis.com/verilator-builds/verilator-v4.210.tar.gz
  tar -C /tools/verilator -xzf verilator-v4.210.tar.gz
  cd /home/ibex
fi

export PATH="/tools/verilator/v4.210/bin:/opt/micromamba/envs/ibex/bin:$PATH"
python3 -m pip uninstall -y fusesoc edalize >/dev/null 2>&1 || true
python3 -m pip install --no-input \
  git+https://github.com/lowRISC/edalize.git@ot \
  git+https://github.com/lowRISC/fusesoc.git@ot \
  mako

cat >/etc/profile.d/ibex-path.sh <<'EOF'
export PATH="/tools/verilator/v4.210/bin:/opt/micromamba/envs/ibex/bin:$PATH"
EOF
chmod +x /etc/profile.d/ibex-path.sh
. /etc/profile.d/ibex-path.sh

git rev-parse HEAD >/tmp/ibex_baseline_commit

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
