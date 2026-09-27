#!/bin/bash
cd /home/opentitan || exit 1
set +e

TEST_NAME="prim_esc_sigint_escalation"
SCRATCH_ROOT="/home/opentitan/.tb_prim_esc"

rm -rf "${SCRATCH_ROOT}"
mkdir -p "${SCRATCH_ROOT}"

# Update the reproducer sources in the writable worktree before running dvsim.
python - <<'PY'
from pathlib import Path


def replace_once(path_str: str, old: str, new: str) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if old in text:
        path.write_text(text.replace(old, new, 1), encoding="utf-8")
        return
    if new in text:
        return
    raise SystemExit(f"missing expected pattern in {path}")


replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "  logic ping_req, ping_ok, integ_fail, esc_req, esc_en;\n",
    "  logic ping_req, ping_ok, integ_fail, esc_req, esc_req_out;\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "    .esc_en_o(esc_en),\n",
    "    .esc_req_o(esc_req_out),\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "    // Drive random length of esc_req and check `esc_en` and `integ_fail` outputs.\n",
    "    // Drive random length of esc_req and check `esc_req_out` and `integ_fail` outputs.\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "    if (esc_en == 0)     test_error(\"Esc_req did not set esc_en!\");\n",
    "    if (esc_req_out == 0) test_error(\"Esc_req did not set esc_req!\");\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "    if (esc_en == 1) test_error(\"Signal integrity error should not set esc_en!\");\n",
    "    if (esc_req_out == 0) test_error(\"Signal integrity error should set esc_req!\");\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "        // `esc_en_o` signal.\n",
    "        // `esc_req_out` signal.\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "        if (esc_en != 1) test_error(\"Design failed to detect ping request timeout!\");\n",
    "        if (esc_req_out != 1) test_error(\"Design failed to detect ping request timeout!\");\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "        if (esc_en == 1)     test_error(\"Ping request should not set esc_en!\");\n",
    "        if (esc_req_out == 1) test_error(\"Ping request should not set esc_req_out!\");\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "    // If cnt_q[0] and cnt_q[1]'s value do not match, deisgn will set `esc_en_o` signal.\n",
    "    // If cnt_q[0] and cnt_q[1]'s value do not match, deisgn will set `esc_req_out` signal.\n",
)
replace_once(
    "hw/ip/prim/dv/prim_esc/tb/prim_esc_tb.sv",
    "    wait (esc_en == 1);\n",
    "    wait (esc_req_out == 1);\n",
)
replace_once(
    "hw/ip/prim/fpv/tb/prim_esc_rxtx_bind_fpv.sv",
    "    .esc_en_o\n",
    "    .esc_req_o\n",
)
replace_once(
    "hw/ip/prim/fpv/tb/prim_esc_rxtx_fpv.sv",
    "  output logic esc_en_o\n",
    "  output logic esc_req_o\n",
)
replace_once(
    "hw/ip/prim/fpv/tb/prim_esc_rxtx_fpv.sv",
    "    .esc_en_o ,\n",
    "    .esc_req_o ,\n",
)
PY

timeout 1800 ./util/dvsim/dvsim.py \
  hw/ip/prim/dv/prim_esc/prim_esc_sim_cfg.hjson \
  -i prim_esc_test \
  -t vcs \
  --local \
  --max-parallel 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --fixed-seed 1 \
  --reseed 1 \
  --no-rerun
rc=$?

if [ "${rc}" -eq 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
