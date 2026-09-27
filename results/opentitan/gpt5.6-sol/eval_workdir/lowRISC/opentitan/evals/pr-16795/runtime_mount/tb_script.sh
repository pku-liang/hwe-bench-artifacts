#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="flash_ctrl_init_status"
TB_ROOT="/home/opentitan/.tb_flash_ctrl_init_status"
SCRATCH_ROOT="${TB_ROOT}/scratch"
RUN_LOG="${TB_ROOT}/dvsim.log"

mkdir -p "${TB_ROOT}"
rm -rf "${SCRATCH_ROOT}"

python3 - <<'PY'
from pathlib import Path

root = Path("/home/opentitan")

seq = root / "hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_init_status_vseq.sv"
seq.write_text(
    """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class flash_ctrl_init_status_vseq extends flash_ctrl_base_vseq;
  `uvm_object_utils(flash_ctrl_init_status_vseq)
  `uvm_object_new

  task body();
    uvm_reg_data_t status;
    bit initialized;

    csr_spinwait(.ptr(ral.status.init_wip), .exp_data(1'b0));
    cfg.clk_rst_vif.wait_clks(5);
    csr_rd(.ptr(ral.status), .value(status));
    initialized = (status >> 5) & 1'b1;

    `uvm_info(`gfn, $sformatf("flash status after init: 0x%0h", status), UVM_MEDIUM)
    if (status[4]) begin
      `uvm_fatal(`gfn, $sformatf("init_wip should be 0 after initialization, got status=0x%0h",
                                 status))
    end
    if (!initialized) begin
      `uvm_fatal(`gfn, $sformatf("initialized bit should be 1 after initialization, got status=0x%0h",
                                 status))
    end
  endtask : body
endclass : flash_ctrl_init_status_vseq
"""
)

def insert_once(path: Path, anchor: str, addition: str) -> None:
    text = path.read_text()
    if addition in text:
        return
    if anchor not in text:
        raise RuntimeError(f"Anchor not found in {path}: {anchor}")
    path.write_text(text.replace(anchor, anchor + addition, 1))

insert_once(
    root / "hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_vseq_list.sv",
    '`include "flash_ctrl_hw_prog_rma_wipe_err_vseq.sv"\n',
    '`include "flash_ctrl_init_status_vseq.sv"\n',
)

insert_once(
    root / "hw/ip/flash_ctrl/dv/env/flash_ctrl_env.core",
    "      - seq_lib/flash_ctrl_hw_prog_rma_wipe_err_vseq.sv: {is_include_file: true}\n",
    "      - seq_lib/flash_ctrl_init_status_vseq.sv: {is_include_file: true}\n",
)

insert_once(
    root / "hw/ip/flash_ctrl/dv/flash_ctrl_base_sim_cfg.hjson",
    "  tests: [\n",
    "    {\n"
    "      name: flash_ctrl_init_status\n"
    "      uvm_test_seq: flash_ctrl_init_status_vseq\n"
    "      reseed: 1\n"
    "    }\n",
)
PY

set +e
timeout 1700 ./util/dvsim/dvsim.py \
  hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  -r 1 \
  --scratch-root "${SCRATCH_ROOT}" |& tee "${RUN_LOG}"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
