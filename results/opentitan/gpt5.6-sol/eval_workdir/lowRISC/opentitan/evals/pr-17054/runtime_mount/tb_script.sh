#!/bin/bash

cd /home/opentitan || exit 1

TEST_NAME="flash_ctrl_rma_mid_read"
SCRATCH_ROOT="/home/opentitan/.tb_flash_ctrl_rma_mid_read"
SEQ_FILE="hw/ip/flash_ctrl/dv/env/seq_lib/${TEST_NAME}_vseq.sv"
VSEQ_LIST="hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_vseq_list.sv"
ENV_CORE="hw/ip/flash_ctrl/dv/env/flash_ctrl_env.core"
SIM_CFG="hw/ip/flash_ctrl/dv/flash_ctrl_base_sim_cfg.hjson"

cat > "$SEQ_FILE" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class flash_ctrl_rma_mid_read_vseq extends flash_ctrl_host_ctrl_arb_vseq;
  `uvm_object_utils(flash_ctrl_rma_mid_read_vseq)
  `uvm_object_new

  localparam time RmaStateTimeoutNs = 500_000;  // 500 us

  virtual task body();
    data_q_t flash_op_data;
    logic [RmaSeedWidth-1:0] rma_seed;
    bit read_done;
    bit rma_progressed;

    `uvm_info(`gfn, "RMA mid-read buffer timing test", UVM_LOW)

    poll_fifo_status = 0;
    cfg.rma_ack_polling_stop = 0;

    init_flash_regions();

    `DV_CHECK_RANDOMIZE_FATAL(this)
    flash_op.op = FlashOpRead;
    flash_op.partition = FlashPartData;
    flash_op.num_words = FIFO_DEPTH;

    cfg.flash_mem_bkdr_init(flash_op.partition, FlashMemInitInvalidate);
    cfg.flash_mem_bkdr_write(.flash_op(flash_op), .scheme(FlashMemInitRandomize));

    rma_seed = 32'h1badc0de;

    fork
      begin : do_ctrl_read
        flash_ctrl_start_op(flash_op);
        flash_ctrl_read(flash_op.num_words, flash_op_data, poll_fifo_status);
        wait_flash_op_done();
        read_done = 1'b1;
      end

      begin : do_rma_req
        wait(cfg.flash_ctrl_vif.ctrl_fsm_idle == 1'b0);
        cfg.clk_rst_vif.wait_clks(10);

        fork
          begin : rma_thread
            `uvm_info(`gfn, "Issuing RMA request during controller read", UVM_LOW)
            send_rma_req(rma_seed);
          end

          begin : progress_thread
            `DV_SPINWAIT(wait(cfg.flash_ctrl_vif.rma_state == StRmaEraseWait);,
                         "Timed out waiting for rma_state StRmaEraseWait",
                         RmaStateTimeoutNs)
            rma_progressed = 1'b1;
          end
        join_any
        disable fork;
      end
    join

    `DV_CHECK_EQ(read_done, 1'b1, "Controller read did not complete")
    `DV_CHECK_EQ(rma_progressed, 1'b1, "RMA did not reach StRmaEraseWait")
  endtask
endclass
EOF

python - <<'PY'
from pathlib import Path

env_core = Path("hw/ip/flash_ctrl/dv/env/flash_ctrl_env.core")
core_line = "      - seq_lib/flash_ctrl_rma_mid_read_vseq.sv: {is_include_file: true}\n"
core_anchor = "      - seq_lib/flash_ctrl_host_ctrl_arb_vseq.sv: {is_include_file: true}\n"
text = env_core.read_text(encoding="utf-8")
if core_line not in text:
    if core_anchor not in text:
        raise SystemExit("missing host_ctrl_arb anchor in flash_ctrl_env.core")
    text = text.replace(core_anchor, core_anchor + core_line)
    env_core.write_text(text, encoding="utf-8")

vseq_list = Path("hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_vseq_list.sv")
include_line = '`include "flash_ctrl_rma_mid_read_vseq.sv"\n'
anchor_line = '`include "flash_ctrl_host_ctrl_arb_vseq.sv"\n'
text = vseq_list.read_text(encoding="utf-8")
if include_line not in text:
    if anchor_line not in text:
        raise SystemExit("missing host_ctrl_arb anchor in flash_ctrl_vseq_list.sv")
    text = text.replace(anchor_line, anchor_line + include_line)
    vseq_list.write_text(text, encoding="utf-8")

sim_cfg = Path("hw/ip/flash_ctrl/dv/flash_ctrl_base_sim_cfg.hjson")
test_name = "flash_ctrl_rma_mid_read"
if test_name not in sim_cfg.read_text(encoding="utf-8"):
    anchor = """    {
      name: flash_ctrl_host_ctrl_arb
      uvm_test_seq: flash_ctrl_host_ctrl_arb_vseq
      run_opts: ["+zero_delays=1", "+test_timeout_ns=300_000_000_000"]
      reseed: 5
    }
"""
    insert = anchor + """    {
      name: flash_ctrl_rma_mid_read
      uvm_test_seq: flash_ctrl_rma_mid_read_vseq
      run_opts: ["+zero_delays=1", "+test_timeout_ns=20_000_000"]
      reseed: 1
    }
"""
    text = sim_cfg.read_text(encoding="utf-8")
    if anchor not in text:
        raise SystemExit("missing host_ctrl_arb anchor in flash_ctrl_base_sim_cfg.hjson")
    sim_cfg.write_text(text.replace(anchor, insert), encoding="utf-8")
PY

rm -rf "$SCRATCH_ROOT"
mkdir -p "$SCRATCH_ROOT"

set +e
timeout 1800s python ./util/dvsim/dvsim.py ./hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson \
  -i "$TEST_NAME" \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --local \
  -mp 4 \
  --scratch-root "$SCRATCH_ROOT" \
  --branch "$TEST_NAME"
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
