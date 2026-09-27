#!/bin/bash
cd /home/opentitan || exit 1
set +e

python - <<'PY'
from pathlib import Path

root = Path("/home/opentitan")

seq_path = root / "hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_rd_no_op_vseq.sv"
seq_path.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class flash_ctrl_rd_no_op_vseq extends flash_ctrl_base_vseq;
  `uvm_object_utils(flash_ctrl_rd_no_op_vseq)
  `uvm_object_new

  virtual task body();
    bit [TL_DW-1:0] data = '0;
    uvm_reg_addr_t rd_fifo_addr;

    // This reproducer only cares whether the access returns or stalls.
    // Disable the scoreboard so it does not enforce the old no-error assumption.
    cfg.en_scb = 1'b0;
    cfg.en_scb_tl_err_chk = 1'b0;

    // Reading the software read window without an active flash read operation
    // must return a TL error instead of stalling the bus forever.
    rd_fifo_addr = ral.rd_fifo.get_address(0, ral.default_map);
    tl_access(.addr(rd_fifo_addr), .write(0), .data(data), .exp_err_rsp(1'b1));
  endtask
endclass : flash_ctrl_rd_no_op_vseq
""",
    encoding="utf-8",
)

vseq_list = root / "hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_vseq_list.sv"
include = '`include "flash_ctrl_rd_no_op_vseq.sv"\n'
text = vseq_list.read_text(encoding="utf-8")
if include not in text:
    vseq_list.write_text(text.rstrip() + "\n" + include, encoding="utf-8")

core = root / "hw/ip/flash_ctrl/dv/env/flash_ctrl_env.core"
core_line = "      - seq_lib/flash_ctrl_rd_no_op_vseq.sv: {is_include_file: true}\n"
core_anchor = "      - seq_lib/flash_ctrl_rand_ops_vseq.sv: {is_include_file: true}\n"
text = core.read_text(encoding="utf-8")
if core_line not in text:
    core.write_text(text.replace(core_anchor, core_anchor + core_line), encoding="utf-8")

cfg = root / "hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson"
entry = """    {
      name: flash_ctrl_rd_no_op
      uvm_test_seq: flash_ctrl_rd_no_op_vseq
      reseed: 1
    }
"""
text = cfg.read_text(encoding="utf-8")
if "name: flash_ctrl_rd_no_op" not in text:
    marker = "  // List of regressions.\n"
    idx = text.index(marker)
    tests_block = text[:idx]
    suffix = text[idx:]
    insert_at = tests_block.rfind("  ]\n")
    tests_block = tests_block[:insert_at] + entry + tests_block[insert_at:]
    cfg.write_text(tests_block + suffix, encoding="utf-8")
PY

timeout 1800 python util/dvsim/dvsim.py hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson \
  -i flash_ctrl_rd_no_op \
  -t vcs \
  --fixed-seed 1 \
  --local \
  --max-parallel 1 \
  --print-interval 30 \
  --scratch-root /home/opentitan/.tb_flash_ctrl_rd_no_op \
  --branch tb9511 \
  --no-rerun \
  --purge
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: flash_ctrl_rd_no_op ... PASS"
else
  echo "TEST: flash_ctrl_rd_no_op ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
