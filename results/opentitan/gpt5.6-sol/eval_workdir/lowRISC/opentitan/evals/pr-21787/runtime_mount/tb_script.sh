#!/bin/bash
set -u

cd /home/opentitan || exit 1

TEST_NAME=entropy_src_rng_forced_max_rate
SIM_CFG=hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
LOG="$TB_ROOT/dvsim.log"

mkdir -p "$TB_ROOT"

python - <<'PY'
from pathlib import Path

env_cfg = Path("hw/ip/entropy_src/dv/env/entropy_src_env_cfg.sv")
env_cfg_text = env_cfg.read_text(encoding="utf-8")
env_cfg_needle = "  // Whether to keep the default response on the XHT interface at all time.\n"
env_cfg_insert = (
    "  // host_delay_max value for the RNG agent. This can be overwritten by tests.\n"
    "  int rng_max_delay = 12;\n\n"
    + env_cfg_needle
)
if "int rng_max_delay = 12;" not in env_cfg_text:
    env_cfg_text = env_cfg_text.replace(env_cfg_needle, env_cfg_insert)
    env_cfg.write_text(env_cfg_text, encoding="utf-8")

test_file = Path("hw/ip/entropy_src/dv/tests/entropy_src_rng_forced_max_rate_test.sv")
test_file.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class entropy_src_rng_forced_max_rate_test extends entropy_src_rng_max_rate_test;

  `uvm_component_utils(entropy_src_rng_forced_max_rate_test)
  `uvm_component_new

  function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    cfg.rng_max_delay = 1;
    cfg.m_rng_agent_cfg.zero_delays = 0;
    cfg.m_rng_agent_cfg.host_delay_min = 1;
    cfg.m_rng_agent_cfg.host_delay_max = 1;
    cfg.m_tl_agent_cfg.d_ready_delay_max = 5;
  endfunction
endclass
""",
    encoding="utf-8",
)

test_core = Path("hw/ip/entropy_src/dv/tests/entropy_src_test.core")
test_core_text = test_core.read_text(encoding="utf-8")
test_core_line = "      - entropy_src_rng_forced_max_rate_test.sv: {is_include_file: true}\n"
test_core_needle = "      - entropy_src_rng_max_rate_test.sv: {is_include_file: true}\n"
if test_core_line not in test_core_text:
    test_core_text = test_core_text.replace(test_core_needle, test_core_needle + test_core_line)
    test_core.write_text(test_core_text, encoding="utf-8")

test_pkg = Path("hw/ip/entropy_src/dv/tests/entropy_src_test_pkg.sv")
test_pkg_text = test_pkg.read_text(encoding="utf-8")
test_pkg_line = '  `include "entropy_src_rng_forced_max_rate_test.sv"\n'
test_pkg_needle = '  `include "entropy_src_rng_max_rate_test.sv"\n'
if test_pkg_line not in test_pkg_text:
    test_pkg_text = test_pkg_text.replace(test_pkg_needle, test_pkg_needle + test_pkg_line)
    test_pkg.write_text(test_pkg_text, encoding="utf-8")

sim_cfg = Path("hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson")
sim_cfg_text = sim_cfg.read_text(encoding="utf-8")
sim_cfg_needle = "    {\n      name: entropy_src_rng_with_xht_rsps\n"
sim_cfg_insert = (
    "    {\n"
    "      name: entropy_src_rng_forced_max_rate\n"
    "      uvm_test: entropy_src_rng_forced_max_rate_test\n"
    "      uvm_test_seq: entropy_src_rng_vseq\n"
    "    }\n\n"
    + sim_cfg_needle
)
if "name: entropy_src_rng_forced_max_rate" not in sim_cfg_text:
    sim_cfg_text = sim_cfg_text.replace(sim_cfg_needle, sim_cfg_insert)
    sim_cfg.write_text(sim_cfg_text, encoding="utf-8")
PY

set +e
python util/dvsim/dvsim.py "$SIM_CFG" \
  -i "$TEST_NAME" \
  -r 1 \
  -t vcs \
  --build-opts +define+RNG_BUS_WIDTH=4 +define+RNG_BUS_BIT_SEL_WIDTH=2 +define+EN_CS_AES_HALT_REQ_IF=1 +define+DISTR_FIFO_DEPTH=2 \
  --fixed-seed 424242 \
  --build-seed 307146402 \
  --scratch-root "$TB_ROOT/scratch" \
  -mp 1 \
  --local \
  --print-interval 30 \
  --no-rerun \
  --build-timeout-mins 20 \
  --run-timeout-mins 10 \
  2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
