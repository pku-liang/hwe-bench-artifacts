#!/bin/bash
cd /home/opentitan
set -uo pipefail

TEST_NAME="prim_sync_alert_seed_613311722"
RUN_DIR="/home/opentitan/.tb_prim_sync_alert"
LOG="$RUN_DIR/dvsim.log"
SCRATCH_ROOT="$RUN_DIR/scratch"

mkdir -p "$RUN_DIR"
rm -rf "$SCRATCH_ROOT"

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  source /etc/opentitan_tools_path.sh
fi

python - <<'PY'
from pathlib import Path

path = Path("/home/opentitan/hw/ip/prim/dv/prim_alert/tb/prim_alert_tb.sv")
text = path.read_text(encoding="utf-8")
old = """    // Sequence 3) Ping request sequence.\n    // Loop the ping request twice to cover the alert_rx.ping_p/n toggle coverage.\n    for (int i = 0; i < 2; i++) begin\n      int rand_wait_init_trig = $urandom_range(1, WaitAlertHandshakeDone + 10);\n      main_clk.wait_clks($urandom_range(MinHandshakeWait, 10));\n      ping_req = 1;\n      fork\n        begin\n          `DV_SPINWAIT(wait (ping_ok == 1);, , , \"Wait for ping_ok timeout\");\n          ping_req = 0;\n          main_clk.wait_clks(WaitCycle + WaitAlertHandshakeDone);\n        end\n        begin\n          main_clk.wait_clks(rand_wait_init_trig);\n          init_trig = prim_mubi_pkg::MuBi4True;\n        end\n      join_any\n      disable fork;\n      if (init_trig == prim_mubi_pkg::MuBi4True) begin\n        ping_req = 0;\n        main_clk.wait_clks($urandom_range(0, 10));\n        init_trig = prim_mubi_pkg::MuBi4False;\n        main_clk.wait_clks(WaitAlertInitDone);\n      end\n      $display($sformatf(\"[prim_alert_seq] Ping request sequence[%0d] finished!\", i));\n    end\n"""
new = """    // Sequence 3) Ping request sequence.\n    for (int num_trans = 0; num_trans < 10; num_trans++) begin\n      fork\n        begin\n          main_clk.wait_clks($urandom_range(MinHandshakeWait, 10));\n          ping_req = 1;\n          `DV_SPINWAIT(wait (ping_ok == 1);, , , \"Wait for ping_ok timeout\");\n          ping_req = 0;\n          main_clk.wait_clks(WaitCycle + WaitAlertHandshakeDone);\n        end\n        begin\n          if ($urandom_range(0, 1)) begin\n            main_clk.wait_clks($urandom_range(1, WaitAlertHandshakeDone + 10));\n            init_trig = prim_mubi_pkg::MuBi4True;\n            main_clk.wait_clks($urandom_range(0, 10));\n            init_trig = prim_mubi_pkg::MuBi4False;\n            main_clk.wait_clks(WaitAlertInitDone);\n          end\n        end\n      join\n      $display($sformatf(\"[prim_alert_seq] Ping request sequence[%0d] finished!\", num_trans));\n    end\n"""

if old in text:
    text = text.replace(old, new, 1)
elif new in text:
    pass
else:
    raise SystemExit("failed to locate prim_alert ping sequence block")

path.write_text(text, encoding="utf-8")
PY

echo "HWE_BENCH_RESULTS_START"

python util/dvsim/dvsim.py hw/ip/prim/dv/prim_alert/prim_alert_sim_cfg.hjson \
  -i prim_sync_alert \
  --local \
  --max-parallel 1 \
  --reseed 1 \
  --seeds 613311722 \
  --proj-root /home/opentitan \
  --scratch-root "$SCRATCH_ROOT" \
  --branch hwe-bench \
  --purge 2>&1 | tee "$LOG"
cmd_rc=${PIPESTATUS[0]}

if [[ $cmd_rc -eq 0 ]]; then
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

echo "TEST: ${TEST_NAME} ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit 1
