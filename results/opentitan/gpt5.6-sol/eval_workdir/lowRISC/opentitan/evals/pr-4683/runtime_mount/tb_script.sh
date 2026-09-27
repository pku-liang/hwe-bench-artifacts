#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="keymgr_key_version_error"
TB_DIR="/home/opentitan/.tb_keymgr_keyver"
LOG="$TB_DIR/dvsim.log"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > hw/ip/keymgr/dv/env/seq_lib/keymgr_key_version_error_vseq.sv <<'SVEOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class keymgr_key_version_error_vseq extends keymgr_base_vseq;
  `uvm_object_utils(keymgr_key_version_error_vseq)
  `uvm_object_new

  constraint do_op_before_init_c {
    do_op_before_init == 0;
  }

  virtual task wait_for_fail_status();
    csr_spinwait(.ptr(ral.op_status.status), .exp_data(keymgr_pkg::OpWip),
                 .compare_op(CompareOpNe), .spinwait_delay_ns(100));
    csr_rd_check(.ptr(ral.op_status.status), .compare_value(keymgr_pkg::OpDoneFail));
    check_interrupts(.interrupts(1 << IntrOpDone), .check_set(1));
  endtask

  virtual task body();
    `uvm_info(`gfn, "Drive deterministic key version error", UVM_MEDIUM)

    keymgr_advance(.wait_done(1));
    keymgr_advance(.wait_done(1));

    ral.max_creator_key_ver.set(32'h0);
    csr_update(.csr(ral.max_creator_key_ver));
    ral.key_version.set(32'h1);
    csr_update(.csr(ral.key_version));

    ral.control.start.set(1'b1);
    ral.control.operation.set(keymgr_pkg::OpGenSwOut);
    ral.control.dest_sel.set(keymgr_pkg::None);
    csr_update(.csr(ral.control));
    ral.control.start.set(1'b0);

    wait_for_fail_status();
  endtask
endclass : keymgr_key_version_error_vseq
SVEOF

python - <<'PY'
from pathlib import Path

env_core = Path("/home/opentitan/hw/ip/keymgr/dv/env/keymgr_env.core")
text = env_core.read_text(encoding="utf-8")
entry = "      - seq_lib/keymgr_key_version_error_vseq.sv: {is_include_file: true}\n"
anchor = "      - seq_lib/keymgr_invalid_kmac_input_vseq.sv: {is_include_file: true}\n"
if entry not in text:
    text = text.replace(anchor, anchor + entry)
    env_core.write_text(text, encoding="utf-8")

vseq_list = Path("/home/opentitan/hw/ip/keymgr/dv/env/seq_lib/keymgr_vseq_list.sv")
text = vseq_list.read_text(encoding="utf-8")
entry = '`include "keymgr_key_version_error_vseq.sv"\n'
anchor = '`include "keymgr_invalid_kmac_input_vseq.sv"\n'
if entry not in text:
    text = text.replace(anchor, anchor + entry)
    vseq_list.write_text(text, encoding="utf-8")

sim_cfg = Path("/home/opentitan/hw/ip/keymgr/dv/keymgr_sim_cfg.hjson")
text = sim_cfg.read_text(encoding="utf-8")
block = """
    {
      name: keymgr_key_version_error
      uvm_test_seq: keymgr_key_version_error_vseq
    }
"""
anchor = """
    {
      name: keymgr_invalid_kmac_input
      uvm_test_seq: keymgr_invalid_kmac_input_vseq
    }
"""
if "name: keymgr_key_version_error" not in text:
    text = text.replace(anchor, anchor + block)
    sim_cfg.write_text(text, encoding="utf-8")

utils = Path("/home/opentitan/util/dvsim/utils.py")
text = utils.read_text(encoding="utf-8")
old = """    html_text = transform(html_text,
                          external_styles=css_file,
                          cssutils_logging_level=log.ERROR)
"""
new = """    html_text = transform(html_text,
                          external_styles=css_file,
                          cssutils_logging_level=log.ERROR,
                          allow_loading_external_files=True)
"""
if "allow_loading_external_files=True" not in text:
    if old not in text:
        raise RuntimeError("Unable to patch util/dvsim/utils.py for premailer compatibility")
    utils.write_text(text.replace(old, new, 1), encoding="utf-8")
PY

set +e
python util/dvsim/dvsim.py hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i "$TEST_NAME" \
  -t vcs \
  --fixed-seed 1 \
  --scratch-root "$TB_DIR" \
  --purge \
  --max-parallel 1 \
  --print-interval 1 \
  --verbose=debug 2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
