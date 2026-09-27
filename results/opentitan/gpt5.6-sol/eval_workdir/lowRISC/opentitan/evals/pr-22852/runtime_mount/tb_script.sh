#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="hmac_secure_wipe_overwrite"
TB_DIR="/home/opentitan/.tb_hmac_secure_wipe"
LOG_DIR="$TB_DIR/logs"
SCRATCH_DIR="$TB_DIR/scratch"
VSEQ_FILE="/home/opentitan/hw/ip/hmac/dv/env/seq_lib/hmac_secure_wipe_overwrite_vseq.sv"
VSEQ_LIST_FILE="/home/opentitan/hw/ip/hmac/dv/env/seq_lib/hmac_vseq_list.sv"
SIM_CFG_FILE="$TB_DIR/hmac_secure_wipe_tbgen_sim_cfg.hjson"
RUN_LOG="$LOG_DIR/dvsim.log"

mkdir -p "$LOG_DIR"
rm -rf "$SCRATCH_DIR"

cat > "$VSEQ_FILE" <<'EOF'
// Copyright lowRISC contributors (OpenTitan project).
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class hmac_secure_wipe_overwrite_vseq extends hmac_base_vseq;
  `uvm_object_utils(hmac_secure_wipe_overwrite_vseq)
  `uvm_object_new

  localparam bit [31:0] kWipeValue = 32'hffff_ffff;

  virtual task body();
    bit [31:0] key[];
    bit [7:0] msg[];
    bit [31:0] digest_before[16];
    bit [31:0] digest_after[16];
    bit seen_non_wipe_value;

    key = new[NUM_KEYS];
    foreach (key[i]) begin
      key[i] = 32'h1020_3040 + i;
    end

    msg = new[19];
    msg = '{
      8'h73, 8'h65, 8'h63, 8'h75, 8'h72, 8'h65, 8'h5f, 8'h77, 8'h69, 8'h70,
      8'h65, 8'h5f, 8'h63, 8'h68, 8'h65, 8'h63, 8'h6b, 8'h21, 8'h0a
    };

    hmac_init(.sha_en(1'b1),
              .hmac_en(1'b1),
              .endian_swap(1'b1),
              .digest_swap(1'b1),
              .digest_size(4'b0010),
              .key_length(5'b0_0010),
              .intr_fifo_empty_en(1'b1),
              .intr_hmac_done_en(1'b1),
              .intr_hmac_err_en(1'b1));

    wr_key(key);
    trigger_hash();
    wr_msg(msg, /* non_blocking */ 1'b0);
    trigger_process();

    csr_spinwait(.ptr(ral.intr_state.hmac_done), .exp_data(1'b1));
    csr_wr(.ptr(ral.intr_state.hmac_done), .value(1'b1));

    csr_rd_digest(digest_before);
    seen_non_wipe_value = 1'b0;
    for (int i = 0; i < 8; i++) begin
      if (digest_before[i] != kWipeValue) begin
        seen_non_wipe_value = 1'b1;
      end
    end
    `DV_CHECK_EQ(seen_non_wipe_value, 1'b1,
                 "Digest unexpectedly matched wipe value before wipe_secret")

    csr_wr(.ptr(ral.wipe_secret), .value(kWipeValue));
    cfg.wipe_secret_triggered = 1'b1;
    csr_rd_digest(digest_after);

    for (int i = 0; i < 8; i++) begin
      `DV_CHECK_EQ(digest_after[i], kWipeValue,
                   $sformatf("digest_after[%0d] should be overwritten", i))
    end
    for (int i = 8; i < 16; i++) begin
      `DV_CHECK_EQ(digest_after[i], 32'h0000_0000,
                   $sformatf("digest_after[%0d] should remain zero in SHA-256 mode", i))
    end
    cfg.wipe_secret_triggered = 1'b0;
  endtask
endclass
EOF

sed -i '/hmac_secure_wipe_overwrite_vseq\.sv/d' "$VSEQ_LIST_FILE"
echo '`include "/home/opentitan/hw/ip/hmac/dv/env/seq_lib/hmac_secure_wipe_overwrite_vseq.sv"' \
  >> "$VSEQ_LIST_FILE"

cat > "$SIM_CFG_FILE" <<'EOF'
{
  import_cfgs: ["{proj_root}/hw/ip/hmac/dv/hmac_sim_cfg.hjson"]
  tests: [
    {
      name: hmac_secure_wipe_overwrite
      uvm_test_seq: hmac_secure_wipe_overwrite_vseq
      reseed: 1
    }
  ]
}
EOF

set +e
timeout 1700s ./util/dvsim/dvsim.py "$SIM_CFG_FILE" \
  -i "$TEST_NAME" \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --reseed 1 \
  --scratch-root "$SCRATCH_DIR" \
  --purge \
  2>&1 | tee "$RUN_LOG"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
