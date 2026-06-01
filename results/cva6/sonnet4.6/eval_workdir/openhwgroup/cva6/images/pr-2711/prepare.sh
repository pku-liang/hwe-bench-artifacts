#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"

cd /home/cva6
git reset --hard
git clean -fdx
git checkout 5518a41c08a1949c606d54b9ac631e8f7635e7f3

# This reproducer only builds core packages and csr_regfile directly with Verilator.
# Recursive submodule update is intentionally skipped because this commit's docs submodule
# tree does not update cleanly and is irrelevant to the module-level flow.
git submodule sync --recursive

verilator_script=""
if [[ -f verif/regress/install-verilator.sh ]]; then
  verilator_script="verif/regress/install-verilator.sh"
elif [[ -f ci/install-verilator.sh ]]; then
  verilator_script="ci/install-verilator.sh"
fi

if [[ -z "$verilator_script" ]]; then
  echo "[ERROR] Unable to locate repo Verilator install script"
  exit 1
fi

required_verilator="$(sed -n 's/.*VERILATOR_HASH="\([^"]*\)".*/\1/p' "$verilator_script" | head -n1)"
if [[ -z "$required_verilator" ]]; then
  echo "[ERROR] Unable to determine required Verilator version"
  exit 1
fi

selected_verilator_dir="/tools/verilator-$required_verilator"
if [[ ! -x "$selected_verilator_dir/bin/verilator" ]]; then
  echo "[ERROR] Required preinstalled Verilator not found: $selected_verilator_dir"
  exit 1
fi

ln -sfn "$selected_verilator_dir" /tools/verilator

cat > /etc/cva6_tools_path.sh <<'EOF'
export NUM_JOBS="${NUM_JOBS:-4}"
export VERILATOR_INSTALL_DIR=/tools/verilator
export VERILATOR_ROOT=/tools/verilator
unset VERILATOR_BIN
for d in /tools/verilator/bin; do
  if [[ -d "$d" ]]; then
    export PATH="$d:$PATH"
  fi
done
if [[ -d /tools/verilator/include ]]; then
  export C_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd${C_INCLUDE_PATH:+:$C_INCLUDE_PATH}"
  export CPLUS_INCLUDE_PATH="/tools/verilator/include:/tools/verilator/include/vltstd${CPLUS_INCLUDE_PATH:+:$CPLUS_INCLUDE_PATH}"
fi
EOF

if ! grep -q "/etc/cva6_tools_path.sh" /etc/cva6_bash_env; then
  echo "source /etc/cva6_tools_path.sh" >> /etc/cva6_bash_env
fi

source /etc/cva6_tools_path.sh
unset VERILATOR_BIN
echo "[INFO] Verilator ready: $(verilator --version | head -n1)"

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
