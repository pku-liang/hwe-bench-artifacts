#!/bin/bash
cd /home/opentitan || exit 1

TEST_NAME="entropy_src_threshold_scope_smoke"
SCRATCH_ROOT="/home/opentitan/.tb_entropy_src_threshold_scope"

# Inject the THRESHOLD_SCOPE stimulus into the existing smoke test so both
# baseline and fixed runs exercise the same real DV flow.
python - <<'PY'
from pathlib import Path

path = Path("/home/opentitan/hw/ip/entropy_src/dv/tests/entropy_src_smoke_test.sv")
text = path.read_text(encoding="utf-8")
if "ht_threshold_scope_pct" not in text:
    lines = text.splitlines()
    for idx, line in enumerate(lines):
        if "entropy_data_reg_enable_pct" not in line or "=" not in line:
            continue
        indent = line[: len(line) - len(line.lstrip())]
        prefix = "cfg.dut_cfg." if "cfg.dut_cfg." in line else "cfg."
        lines.insert(idx + 1, f"{indent}{prefix}ht_threshold_scope_pct      = 100;")
        path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        break
    else:
        raise SystemExit("Failed to locate entropy_data_reg_enable_pct assignment in entropy_src_smoke_test.sv")
PY

set +e
timeout 1700 ./util/dvsim/dvsim.py hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson \
  -i entropy_src_smoke \
  -t vcs \
  --local \
  --max-parallel 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --fixed-seed 1 \
  --no-rerun \
  --purge
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
