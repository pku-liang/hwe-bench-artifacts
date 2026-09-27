#!/bin/bash

cd /home/opentitan || exit 1

TEST_NAME="csrng_cs_aes_halt_fourphase"
TB_DIR="/home/opentitan/.tb_csrng_cs_aes_halt"
LOG="$TB_DIR/dvsim.log"
PATCH_LOG="$TB_DIR/runtime_patch.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Keep tool paths available even in non-interactive shells.
  source /etc/opentitan_tools_path.sh
fi

mkdir -p "$TB_DIR"
rm -f "$LOG" "$PATCH_LOG"
rm -rf /home/opentitan/scratch

set +e

python - <<'PY' >"$PATCH_LOG" 2>&1
from pathlib import Path


def replace_once(path_str: str, old: str, new: str) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if new in text:
        return
    if old not in text:
        raise RuntimeError(f"pattern not found in {path}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")


replace_once(
    "/home/opentitan/hw/ip/csrng/dv/env/seq_lib/csrng_alert_vseq.sv",
    "  rand [3:0]  clen;\n  rand [12:0] glen;\n",
    "  rand bit [3:0]  clen;\n  rand bit [12:0] glen;\n",
)

replace_once(
    "/home/opentitan/hw/ip/csrng/dv/env/csrng_env.sv",
    "    cfg.m_aes_halt_agent_cfg.agent_type = push_pull_agent_pkg::PullAgent;\n"
    "    cfg.m_aes_halt_agent_cfg.if_mode    = dv_utils_pkg::Host;\n"
    "    cfg.m_aes_halt_agent_cfg.en_cov     = cfg.en_cov;\n",
    "    cfg.m_aes_halt_agent_cfg.agent_type          = push_pull_agent_pkg::PullAgent;\n"
    "    cfg.m_aes_halt_agent_cfg.if_mode             = dv_utils_pkg::Host;\n"
    "    cfg.m_aes_halt_agent_cfg.pull_handshake_type = push_pull_agent_pkg::FourPhase;\n"
    "    cfg.m_aes_halt_agent_cfg.en_cov              = cfg.en_cov;\n",
)

replace_once(
    "/home/opentitan/hw/ip/csrng/dv/tests/csrng_cmds_test.sv",
    "    `DV_CHECK_RANDOMIZE_FATAL(cfg)\n"
    "    `uvm_info(`gfn, $sformatf(\"%s\", cfg.convert2string()), UVM_LOW)\n",
    "    `DV_CHECK_RANDOMIZE_FATAL(cfg)\n\n"
    "    cfg.aes_halt = 1'b1;\n"
    "    cfg.num_cmds_min = 1;\n"
    "    cfg.num_cmds_max = 1;\n"
    "    cfg.num_disable_enable = 0;\n"
    "    cfg.min_aes_halt_clks = 1;\n"
    "    cfg.max_aes_halt_clks = 2;\n"
    "    cfg.check_int_state = 1'b0;\n"
    "    cfg.m_aes_halt_agent_cfg.zero_delays = 1'b0;\n"
    "    cfg.m_aes_halt_agent_cfg.host_delay_min = 0;\n"
    "    cfg.m_aes_halt_agent_cfg.host_delay_max = 0;\n"
    "    cfg.m_aes_halt_agent_cfg.req_lo_delay_min = 5;\n"
    "    cfg.m_aes_halt_agent_cfg.req_lo_delay_max = 5;\n"
    "    cfg.m_aes_halt_agent_cfg.ack_lo_delay_min = 0;\n"
    "    cfg.m_aes_halt_agent_cfg.ack_lo_delay_max = 0;\n\n"
    "    `uvm_info(`gfn, $sformatf(\"%s\", cfg.convert2string()), UVM_LOW)\n",
)
PY
patch_rc=$?

if [[ $patch_rc -ne 0 ]]; then
  cat "$PATCH_LOG"
  emit_result "FAIL"
  exit $patch_rc
fi

timeout 1800 python util/dvsim/dvsim.py \
  hw/ip/csrng/dv/csrng_sim_cfg.hjson \
  -i csrng_cmds \
  -t vcs \
  --reseed 1 \
  --fixed-seed 1 \
  --build-seed 1 |& tee "$LOG"
rc=${PIPESTATUS[0]}

if [[ $rc -eq 0 ]]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit $rc
