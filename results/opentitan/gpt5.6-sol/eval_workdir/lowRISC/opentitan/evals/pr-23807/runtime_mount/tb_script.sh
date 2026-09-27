#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="usbdev_setup_priority_over_stall_response"
TB_ROOT="/home/opentitan/.tb_${TEST_NAME}"
SEQ_FILE="hw/ip/usbdev/dv/env/seq_lib/${TEST_NAME}_vseq.sv"
SIM_CFG="${TB_ROOT}/${TEST_NAME}_sim_cfg.hjson"
SCRATCH_ROOT="${TB_ROOT}/scratch"
SEED="6059828404840696268329756370818438228836193083784097444560659638759758565984"

mkdir -p "$TB_ROOT"

cat > "$SEQ_FILE" <<'EOF'
// Copyright lowRISC contributors (OpenTitan project).
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class usbdev_setup_priority_over_stall_response_vseq extends usbdev_base_vseq;
  `uvm_object_utils(usbdev_setup_priority_over_stall_response_vseq)

  `uvm_object_new

  virtual task body();
    buf_init();

    // Accept both OUT and SETUP traffic on EP0, but STALL the OUT transaction.
    configure_out_trans(ep_default);
    configure_setup_trans(ep_default);
    csr_wr(.ptr(ral.out_stall[0].endpoint[ep_default]), .value(1'b1));

    // A long OUT packet that is rejected with STALL must still roll back internal RX state.
    send_prnd_out_packet(ep_default, PidTypeData0, .randomize_length(1'b0), .num_of_bytes(64));
    check_response_matches(PidTypeStall);

    // The next SETUP transaction must still be received correctly.
    send_prnd_setup_packet(ep_default);
    check_response_matches(PidTypeAck);
    check_rx_packet(ep_default, .setup(1'b1), .exp_buffer_id(setup_buffer_id),
                    .exp_byte_data(m_data_pkt.data), .buffer_known(1'b1));
  endtask
endclass : usbdev_setup_priority_over_stall_response_vseq
EOF

if ! grep -q "${TEST_NAME}_vseq.sv" hw/ip/usbdev/dv/env/seq_lib/usbdev_vseq_list.sv; then
  sed -i '/`include "usbdev_setup_priority_vseq.sv"/i `include "usbdev_setup_priority_over_stall_response_vseq.sv"' \
    hw/ip/usbdev/dv/env/seq_lib/usbdev_vseq_list.sv
fi

if ! grep -q "seq_lib/${TEST_NAME}_vseq.sv" hw/ip/usbdev/dv/env/usbdev_env.core; then
  sed -i '/seq_lib\/usbdev_setup_priority_vseq.sv/i\      - seq_lib\/usbdev_setup_priority_over_stall_response_vseq.sv: {is_include_file: true}' \
    hw/ip/usbdev/dv/env/usbdev_env.core
fi

cat > "$SIM_CFG" <<'EOF'
{
  import_cfgs: ["{proj_root}/hw/ip/usbdev/dv/usbdev_sim_cfg.hjson"]
  tests: [
    {
      name: usbdev_setup_priority_over_stall_response
      uvm_test_seq: usbdev_setup_priority_over_stall_response_vseq
      reseed: 1
    }
  ]
}
EOF

rm -rf "$SCRATCH_ROOT"
mkdir -p "$SCRATCH_ROOT"

set +e
timeout 1800 ./util/dvsim/dvsim.py "$SIM_CFG" \
  -i "$TEST_NAME" \
  -t vcs \
  --fixed-seed "$SEED" \
  --scratch-root "$SCRATCH_ROOT" \
  -v m
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
