#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

cd /home/cva6
git reset --hard
git clean -fdx
git checkout 90d780eb14bb99624ad9a377b5140f1781647a33
git submodule sync --recursive
git submodule update --init --recursive

if [[ -f /home/cva6/verif/regress/install-verilator.sh ]]; then
  verilator_script="/home/cva6/verif/regress/install-verilator.sh"
elif [[ -f /home/cva6/ci/install-verilator.sh ]]; then
  verilator_script="/home/cva6/ci/install-verilator.sh"
else
  echo "[ERROR] Unable to locate install-verilator.sh"
  exit 1
fi

required_verilator="$(sed -n 's/.*VERILATOR_HASH=\"\([^\"]*\)\".*/\1/p' "$verilator_script" | head -n1)"
if [[ -z "$required_verilator" ]]; then
  echo "[ERROR] Unable to detect required Verilator version"
  exit 1
fi

preinstalled_verilator="/tools/verilator-${required_verilator}"
if [[ ! -x "${preinstalled_verilator}/bin/verilator" ]]; then
  echo "[ERROR] Required preinstalled Verilator not found at ${preinstalled_verilator}"
  exit 1
fi

mkdir -p /home/cva6/.hwe_tools
ln -sfn "${preinstalled_verilator}" /home/cva6/.hwe_tools/verilator

echo "[INFO] Prepared commit: $(git rev-parse HEAD)"
echo "[INFO] Using Verilator: ${required_verilator}"
echo "[INFO] Verilator symlink: /home/cva6/.hwe_tools/verilator"

# Stage 5: truncate git history to prevent leakage
cd /home/cva6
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
git rev-parse HEAD > /home/cva6_base_commit.txt
echo "[INFO] Baseline commit: $(cat /home/cva6_base_commit.txt)"

echo "[INFO] Environment preparation complete"
