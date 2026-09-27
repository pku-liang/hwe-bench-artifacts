#!/bin/bash
cd /home/opentitan || exit 1
set -uo pipefail

TEST_NAME="clkmgr_jitter_enable_mubi"
RUN_DIR="/home/opentitan/.tb_clkmgr_jitter"
LOG_FILE="${RUN_DIR}/dvsim.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${RUN_DIR}"
mkdir -p "${RUN_DIR}"

python - <<'PY'
from pathlib import Path
import re
import sys


def replace_exact(path_str: str, old: str, new: str) -> None:
    path = Path(path_str)
    data = path.read_text(encoding="utf-8")
    if new in data:
        return
    if old not in data:
        raise RuntimeError(f"pattern not found in {path_str}")
    path.write_text(data.replace(old, new), encoding="utf-8")


def replace_regex(path_str: str, pattern: str, repl: str) -> None:
    path = Path(path_str)
    data = path.read_text(encoding="utf-8")
    if repl in data:
        return
    new_data, count = re.subn(pattern, repl, data, count=1, flags=re.S)
    if count != 1:
        raise RuntimeError(f"regex pattern not found in {path_str}")
    path.write_text(new_data, encoding="utf-8")


replace_exact(
    "hw/ip/clkmgr/dv/env/clkmgr_if.sv",
    """  clk_enables_t        clk_enables_csr;\n  clk_hints_t          clk_hints_csr;\n  lc_ctrl_pkg::lc_tx_t extclk_ctrl_csr_sel;\n  lc_ctrl_pkg::lc_tx_t extclk_ctrl_csr_step_down;\n  logic                jitter_enable_csr;\n""",
    """  clk_enables_t          clk_enables_csr;\n  clk_hints_t            clk_hints_csr;\n  lc_ctrl_pkg::lc_tx_t   extclk_ctrl_csr_sel;\n  lc_ctrl_pkg::lc_tx_t   extclk_ctrl_csr_step_down;\n  prim_mubi_pkg::mubi4_t jitter_enable_csr;\n""",
)
replace_exact(
    "hw/ip/clkmgr/dv/env/clkmgr_if.sv",
    "  function automatic void update_jitter_enable(bit value);\n",
    "  function automatic void update_jitter_enable(prim_mubi_pkg::mubi4_t value);\n",
)

replace_exact(
    "hw/ip/clkmgr/dv/env/clkmgr_scoreboard.sv",
    """              `DV_CHECK_EQ(cfg.clkmgr_vif.jitter_en_o, cfg.clkmgr_vif.jitter_enable_csr,\n                           \"Mismatching jitter enable output\")\n""",
    """              `DV_CHECK_EQ(cfg.clkmgr_vif.jitter_en_o,\n                           prim_mubi_pkg::mubi4_test_true_loose(cfg.clkmgr_vif.jitter_enable_csr),\n                           \"Mismatching jitter enable output\")\n""",
)

replace_regex(
    "hw/ip/clkmgr/dv/env/seq_lib/clkmgr_smoke_vseq.sv",
    r"  task test_jitter\(\);\n.*?  endtask\n",
    """  task test_jitter();\n    bit [TL_DW-1:0] data;\n    data = prim_mubi_pkg::MuBi4True;\n    tl_access(.addr(ral.jitter_enable.get_address()), .write(1'b1), .data(data));\n    cfg.clk_rst_vif.wait_clks(6);\n    data = prim_mubi_pkg::MuBi4False;\n    tl_access(.addr(ral.jitter_enable.get_address()), .write(1'b1), .data(data));\n    cfg.clk_rst_vif.wait_clks(6);\n  endtask\n""",
)
PY
patch_rc=$?
if [ "${patch_rc}" -ne 0 ]; then
  emit_result "FAIL"
  exit "${patch_rc}"
fi

set +e
timeout 1800 ./util/dvsim/dvsim.py hw/ip/clkmgr/dv/clkmgr_sim_cfg.hjson \
  --tool vcs \
  --items clkmgr_smoke \
  --fixed-seed 1 \
  --local \
  --max-parallel 1 \
  --branch tbgen \
  --scratch-root "${RUN_DIR}/scratch" \
  |& tee "${LOG_FILE}"
rc=${PIPESTATUS[0]}
set -e

if [ "${rc}" -eq 0 ]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi
exit "${rc}"
