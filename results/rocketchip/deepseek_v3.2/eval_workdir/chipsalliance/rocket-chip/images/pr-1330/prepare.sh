#!/bin/bash
set -euo pipefail

cd /home/rocket-chip

git checkout -f 8f3009feb1cc5f0242d17822f4578e1a5f8c3e57

tool_dir=/home/rocket-chip/.hwe_tools/iverilog
tool_root="$tool_dir/root"
bin_dir="$tool_root/usr/bin"
lib_dir="$tool_root/usr/lib/x86_64-linux-gnu/ivl"
compat_dir="$tool_root/usr/x86_64-linux-gnu/ivl"
deb_path="$tool_dir/iverilog.deb"
deb_url="http://archive.ubuntu.com/ubuntu/pool/universe/i/iverilog/iverilog_11.0-1.1_amd64.deb"

mkdir -p "$tool_dir"

if [[ ! -x "$bin_dir/iverilog" || ! -x "$bin_dir/vvp" ]]; then
  rm -rf "$tool_root"
  if command -v wget >/dev/null 2>&1; then
    wget -q -O "$deb_path" "$deb_url"
  else
    curl -fsSL -o "$deb_path" "$deb_url"
  fi
  dpkg-deb -x "$deb_path" "$tool_root"
fi

if [[ -d "$lib_dir" && ! -e "$compat_dir" ]]; then
  mkdir -p "$(dirname "$compat_dir")"
  ln -s ../lib/x86_64-linux-gnu/ivl "$compat_dir"
fi

"$bin_dir/iverilog" -V > "$tool_dir/version.txt"

# Stage 5: truncate git history to prevent leakage
cd /home/rocket-chip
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
git rev-parse HEAD > /home/base_commit.txt
echo "[INFO] Baseline commit: $(cat /home/base_commit.txt)"

echo "[INFO] Environment preparation complete"
