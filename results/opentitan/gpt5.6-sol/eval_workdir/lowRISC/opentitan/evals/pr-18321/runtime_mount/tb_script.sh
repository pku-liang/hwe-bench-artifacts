#!/bin/bash
set +e

cd /home/opentitan || exit 1

TEST_NAME="lc_ctrl volatile_raw_unlock persists"
SCRATCH_ROOT="/home/opentitan/.tb_lc_ctrl_volatile_raw_unlock"
SEQ_FILE="/home/opentitan/hw/ip/lc_ctrl/dv/env/seq_lib/lc_ctrl_volatile_raw_unlock_vseq.sv"
ENV_CORE="/home/opentitan/hw/ip/lc_ctrl/dv/env/lc_ctrl_env.core"
VSEQ_LIST="/home/opentitan/hw/ip/lc_ctrl/dv/env/seq_lib/lc_ctrl_vseq_list.sv"
SIM_CFG="/home/opentitan/hw/ip/lc_ctrl/dv/lc_ctrl_sim_cfg.hjson"

python - <<'PY'
from pathlib import Path

seq_text = """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class lc_ctrl_volatile_raw_unlock_vseq extends lc_ctrl_base_vseq;
  `uvm_object_utils(lc_ctrl_volatile_raw_unlock_vseq)

  `uvm_object_new

  virtual task pre_start();
    super.pre_start();
    cfg.en_scb = 0;
    cfg.err_inj = 0;
  endtask

  virtual task drive_otp_i(bit rand_otp_i = 1);
    lc_state = LcStRaw;
    lc_cnt   = LcCnt0;

    cfg.lc_ctrl_vif.init(.lc_state(lc_state), .lc_cnt(lc_cnt), .otp_device_id(cfg.otp_device_id),
                         .otp_manuf_state(cfg.otp_manuf_state),
                         .otp_vendor_test_status(cfg.otp_vendor_test_status));
  endtask

  task body();
    lc_ctrl_state_pkg::lc_token_t token_val;

    cfg.set_test_phase(LcCtrlDutReady);
    csr_rd_check(.ptr(ral.status.ready), .compare_value(1));

    csr_wr(ral.claim_transition_if, CLAIM_TRANS_VAL);
    csr_rd_check(.ptr(ral.claim_transition_if), .compare_value(CLAIM_TRANS_VAL));
    csr_wr(ral.transition_ctrl, 'h2);
    csr_wr(ral.transition_target, {DecLcStateNumRep{DecLcStTestUnlocked0}});

    token_val = lc_ctrl_state_pkg::RndCnstRawUnlockTokenHashed;
    foreach (ral.transition_token[i]) begin
      csr_wr(ral.transition_token[i], token_val[TL_DW-1:0]);
      token_val = token_val >> TL_DW;
    end

    cfg.set_test_phase(LcCtrlWaitTransition);
    csr_wr(ral.transition_cmd, 'h1);

    cfg.clk_rst_vif.wait_clks(5);
    csr_rd_check(.ptr(ral.lc_state), .compare_value({DecLcStateNumRep{DecLcStTestUnlocked0}}));
    csr_rd_check(.ptr(ral.lc_transition_cnt), .compare_value(1));
    cfg.clk_rst_vif.wait_clks(5);
    csr_rd_check(.ptr(ral.lc_state), .compare_value({DecLcStateNumRep{DecLcStTestUnlocked0}}));
    csr_rd_check(.ptr(ral.lc_transition_cnt), .compare_value(1));
  endtask

endclass : lc_ctrl_volatile_raw_unlock_vseq
"""


def insert_once(path_str: str, anchor: str, addition: str) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if addition in text:
        return
    if anchor not in text:
        raise SystemExit(f"failed to find anchor in {path}")
    path.write_text(text.replace(anchor, anchor + addition, 1), encoding="utf-8")


Path("/home/opentitan/hw/ip/lc_ctrl/dv/env/seq_lib").mkdir(parents=True, exist_ok=True)
Path("/home/opentitan/hw/ip/lc_ctrl/dv/env/seq_lib/lc_ctrl_volatile_raw_unlock_vseq.sv").write_text(
    seq_text,
    encoding="utf-8",
)

insert_once(
    "/home/opentitan/hw/ip/lc_ctrl/dv/env/lc_ctrl_env.core",
    "      - seq_lib/lc_ctrl_base_vseq.sv: {is_include_file: true}\n",
    "      - seq_lib/lc_ctrl_volatile_raw_unlock_vseq.sv: {is_include_file: true}\n",
)
insert_once(
    "/home/opentitan/hw/ip/lc_ctrl/dv/env/seq_lib/lc_ctrl_vseq_list.sv",
    '`include "lc_ctrl_base_vseq.sv"\n',
    '`include "lc_ctrl_volatile_raw_unlock_vseq.sv"\n',
)
insert_once(
    "/home/opentitan/hw/ip/lc_ctrl/dv/lc_ctrl_sim_cfg.hjson",
    "    {\n      name: lc_ctrl_smoke\n      uvm_test_seq: lc_ctrl_smoke_vseq\n    }\n",
    "\n    {\n      name: lc_ctrl_volatile_raw_unlock\n      uvm_test_seq: lc_ctrl_volatile_raw_unlock_vseq\n      reseed: 1\n    }\n",
)
PY
prep_rc=$?

if [ "$prep_rc" -ne 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "$prep_rc"
fi

export PATH="/tools/riscv/bin:$PATH"

timeout 1800 python util/dvsim/dvsim.py hw/ip/lc_ctrl/dv/lc_ctrl_sim_cfg.hjson \
  -i lc_ctrl_volatile_raw_unlock \
  -t vcs \
  --local \
  --purge \
  --max-parallel 1 \
  --build-timeout-mins 20 \
  --run-timeout-mins 10 \
  --fixed-seed 1 \
  --build-seed 1 \
  --scratch-root "$SCRATCH_ROOT"
rc=$?

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
