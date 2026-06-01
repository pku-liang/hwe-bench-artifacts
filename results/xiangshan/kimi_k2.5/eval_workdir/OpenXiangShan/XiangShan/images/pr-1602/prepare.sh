#!/bin/bash
set -euo pipefail

export NUM_JOBS="${NUM_JOBS:-4}"
export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan

write_tools_env() {
  cat > /etc/xiangshan_tools_path.sh <<'EOF'
export NUM_JOBS="${NUM_JOBS:-4}"
export MAKEFLAGS="-j${NUM_JOBS}"
export NOOP_HOME=/home/xiangshan
export XIANGSHAN_HOME=/home/xiangshan
export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export MILL_VERSION=0.9.8
export RISCV_HOME=/tools/riscv
export VERILATOR_ROOT=/tools/verilator
export VERILATOR_BIN=verilator_bin
for d in /usr/local/bin /tools/bin /tools/mill/bin /tools/verilator/bin /tools/riscv/bin; do
  if [[ -d "$d" ]]; then
    export PATH="$d:$PATH"
  fi
done
if [[ -d /tools/riscv/lib ]]; then
  export LIBRARY_PATH="/tools/riscv/lib${LIBRARY_PATH:+:$LIBRARY_PATH}"
  export LD_LIBRARY_PATH="/tools/riscv/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
EOF
}

cd /home/xiangshan
git reset --hard
git clean -fdx
git checkout 11dc124d7787413737447dc25095ab79866b4b2b
git submodule sync --recursive || true
git submodule update --init difftest fudian huancun ready-to-run rocket-chip
(cd fudian && git submodule update --init berkeley-softfloat-3 berkeley-testfloat-3)
(cd rocket-chip && git submodule update --init api-config-chipsalliance hardfloat)
(cd huancun && git submodule update --init rocket-chip)
(cd huancun/rocket-chip && git submodule update --init api-config-chipsalliance chisel3 firrtl hardfloat)

export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
export PATH="/usr/local/bin:$JAVA_HOME/bin:/tools/bin:/tools/mill/bin:$PATH"
/usr/local/bin/install-mill-version 0.9.8
export MILL_VERSION=0.9.8
/usr/local/bin/install-riscv-toolchain /tools/riscv
ln -sfn /tools/verilator-v4.210 /tools/verilator
if [[ -d /tools/verilator/share/verilator/include ]]; then
  ln -sfn /tools/verilator/share/verilator/include /tools/verilator/include
fi

write_tools_env
touch /etc/xiangshan_bash_env
if ! grep -q "/etc/xiangshan_tools_path.sh" /etc/xiangshan_bash_env; then
  echo "source /etc/xiangshan_tools_path.sh" >> /etc/xiangshan_bash_env
fi
source /etc/xiangshan_tools_path.sh

# This historical tree depends on a removed Chisel snapshot in hardfloat.
sed -i 's/3\.5-SNAPSHOT/3.5.0/g' rocket-chip/hardfloat/build.sc

echo "[INFO] Java: $(java -version 2>&1 | head -n1)"
echo "[INFO] Mill: $(env MILL_VERSION=0.9.8 /usr/local/bin/mill --version | head -n1)"
echo "[INFO] Verilator: $(verilator --version | head -n1)"

# Stage 5: truncate git history to prevent leakage
cd /home/xiangshan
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
