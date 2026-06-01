#!/bin/bash
set -euo pipefail

cd /home/caliptra-rtl
git checkout -q f34255ee071319b884fba171c52d19107601489e
git submodule update --init --recursive || true

mkdir -p /home/caliptra-rtl/.hwe-bin
cat > /home/caliptra-rtl/.hwe-bin/git <<'EOF'
#!/bin/bash
if [[ "$1" == "apply" && "$2" == "/home/fix.patch" ]]; then
  exec /usr/bin/git apply --whitespace=nowarn --exclude=docs/Caliptra_Integration_Specification.pdf "$2"
fi
exec /usr/bin/git "$@"
EOF
chmod +x /home/caliptra-rtl/.hwe-bin/git

if ! grep -q '/home/caliptra-rtl/.hwe-bin' /etc/caliptra_bash_env; then
  printf 'export PATH=/home/caliptra-rtl/.hwe-bin:$PATH\n' >> /etc/caliptra_bash_env
fi

# Stage 5: truncate git history to prevent leakage
cd /home/caliptra-rtl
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
