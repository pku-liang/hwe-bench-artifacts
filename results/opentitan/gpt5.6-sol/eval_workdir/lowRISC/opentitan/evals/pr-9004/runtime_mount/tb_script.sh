#!/bin/bash
cd /home/opentitan || exit 1
set +e
set -o pipefail

TEST_NAME="sram_ctrl_main_mem_tl_errors_gated"
TB_ROOT="/home/opentitan/.tb_sram_ctrl_mem_tl_errors_gated"
DVSIM_ROOT="${TB_ROOT}/scratch"
DVSIM_LOG="${TB_ROOT}/dvsim.log"
BRANCH_TAG="tb_sram_ctrl_main_mem_tl_errors_gated"

mkdir -p "${TB_ROOT}"

cat > hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_mem_tl_errors_gated_vseq.sv <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class sram_ctrl_mem_tl_errors_gated_vseq extends sram_ctrl_mem_tl_errors_vseq;

  `uvm_object_utils(sram_ctrl_mem_tl_errors_gated_vseq)
  `uvm_object_new

  virtual task body();
    set_tl_assert_en(.enable(0));
    super.body();
    csr_utils_pkg::wait_no_outstanding_access();
    set_tl_assert_en(.enable(1));
  endtask : body

endclass
EOF

python - <<'PY'
from pathlib import Path

vseq = Path("hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_vseq_list.sv")
text = vseq.read_text(encoding="utf-8")
needle = '`include "sram_ctrl_mem_tl_errors_vseq.sv"\n'
if 'sram_ctrl_mem_tl_errors_gated_vseq.sv' not in text:
    text = text.replace(needle, needle + '`include "sram_ctrl_mem_tl_errors_gated_vseq.sv"\n')
vseq.write_text(text, encoding="utf-8")

core = Path("hw/ip/sram_ctrl/dv/env/sram_ctrl_env.core")
text = core.read_text(encoding="utf-8")
needle = '      - seq_lib/sram_ctrl_mem_tl_errors_vseq.sv: {is_include_file: true}\n'
if 'sram_ctrl_mem_tl_errors_gated_vseq.sv' not in text:
    text = text.replace(
        needle,
        needle + '      - seq_lib/sram_ctrl_mem_tl_errors_gated_vseq.sv: {is_include_file: true}\n',
    )
core.write_text(text, encoding="utf-8")

cfg = Path("hw/ip/sram_ctrl/dv/sram_ctrl_base_sim_cfg.hjson")
text = cfg.read_text(encoding="utf-8")
needle = '    {\n      name: "{variant}_mem_tl_errors"\n      uvm_test_seq: sram_ctrl_mem_tl_errors_vseq\n    }\n'
insert = needle + '    {\n      name: "{variant}_mem_tl_errors_gated"\n      uvm_test_seq: sram_ctrl_mem_tl_errors_gated_vseq\n    }\n'
if 'mem_tl_errors_gated' not in text:
    text = text.replace(needle, insert)
cfg.write_text(text, encoding="utf-8")
PY

source /etc/opentitan_tools_path.sh
rm -rf "${DVSIM_ROOT}"

timeout 1800 python ./util/dvsim/dvsim.py hw/ip/sram_ctrl/dv/sram_ctrl_main_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --local \
  --max-parallel 1 \
  --reseed 1 \
  --fixed-seed 1 \
  --no-rerun \
  --scratch-root "${DVSIM_ROOT}" \
  --branch "${BRANCH_TAG}" 2>&1 | tee "${DVSIM_LOG}"
rc=${PIPESTATUS[0]}

if [ "${rc}" -eq 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
fi

exit "${rc}"
