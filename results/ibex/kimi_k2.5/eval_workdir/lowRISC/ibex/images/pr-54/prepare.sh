#!/bin/bash
set -e

# Stage 1: checkout base_sha in a clean workspace (+submodules)
cd /home/ibex
git reset --hard
git clean -fdx
git checkout cd15ce88beba8ed8496f414af361f664764f47e2
git submodule update --init --recursive || true

# Stage 2: install the simulator required by this reproducer
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends iverilog
rm -rf /var/lib/apt/lists/*

# Stage 3: persist PATH for future shells
cat > /etc/ibex_tools_path.sh <<'EOF'
export PATH="/usr/bin:$PATH"
EOF
touch /etc/ibex_bash_env
if ! grep -q "/etc/ibex_tools_path.sh" /etc/ibex_bash_env; then
  echo "source /etc/ibex_tools_path.sh" >> /etc/ibex_bash_env
fi

# Stage 4: apply PATH for current shell
source /etc/ibex_tools_path.sh

# Stage 5: record baseline commit
BASE_FILE="/home/ibex_base_commit.txt"
git rev-parse HEAD > "${BASE_FILE}"
echo "[INFO] Baseline HEAD recorded to ${BASE_FILE}: $(cat "${BASE_FILE}")"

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
