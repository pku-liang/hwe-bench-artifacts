#!/bin/bash
cd /home/opentitan
set -euo pipefail

WORKDIR=/home/opentitan/.tb_usbdev_rxenable_out
SCRATCH_ROOT="$WORKDIR/scratch"
LOG="$WORKDIR/dvsim.log"

mkdir -p "$WORKDIR"
rm -rf "$SCRATCH_ROOT"

cat > hw/ip/usbdev/dv/env/seq_lib/usbdev_av_empty_vseq.sv <<'EOF'
// Copyright lowRISC contributors (OpenTitan project).
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class usbdev_av_empty_vseq extends usbdev_base_vseq;
  `uvm_object_utils(usbdev_av_empty_vseq)

  `uvm_object_new

  localparam int unsigned NEndpointsLocal = usbdev_reg_pkg::NEndpoints;
  localparam bit [NEndpointsLocal-1:0] EpAll = {NEndpointsLocal{1'b1}};
  localparam bit [NEndpointsLocal-1:0] EpOdd = {((NEndpointsLocal + 1) / 2){2'b10}};
  localparam bit [NEndpointsLocal-1:0] EpEven = EpOdd >> 1;

  task pre_start();
    do_agent_connect = 1'b1;
    do_agent_activate = 1'b0;
    do_usbdev_init = 1'b0;
    super.pre_start();
  endtask

  task automatic write_rxenable(bit [31:0] wr_data);
    bit [31:0] reg_addr;
    reg_addr = ral.default_map.get_base_addr() + usbdev_reg_pkg::USBDEV_RXENABLE_OUT_OFFSET;
    tl_access(.addr(reg_addr), .write(1'b1), .data(wr_data));
  endtask

  task automatic check_rxenable(bit [31:0] exp_data, string msg);
    bit [31:0] reg_addr;
    bit [31:0] rd_data;
    reg_addr = ral.default_map.get_base_addr() + usbdev_reg_pkg::USBDEV_RXENABLE_OUT_OFFSET;
    rd_data = '0;
    tl_access(.addr(reg_addr), .write(1'b0), .data(rd_data));
    `DV_CHECK_EQ_FATAL(rd_data, exp_data, msg)
  endtask

  task body();
    write_rxenable(EpAll);
    check_rxenable(EpAll, "full enable write failed");

    // Preserve one half of the endpoints while clearing the other half.
    // The fixed design interprets the upper half-word as a write mask.
    write_rxenable(EpOdd << 16);
    check_rxenable(EpOdd, "conditional clear did not preserve the masked endpoints");

    write_rxenable(EpEven);
    check_rxenable(EpEven, "plain overwrite did not update endpoint enables");
  endtask

endclass : usbdev_av_empty_vseq
EOF

set +e
python ./util/dvsim/dvsim.py hw/ip/usbdev/dv/usbdev_sim_cfg.hjson \
  -i usbdev_av_empty \
  -t vcs \
  --local \
  --scratch-root "$SCRATCH_ROOT" \
  --fixed-seed 1 \
  --build-seed 1 \
  --max-parallel 1 \
  --no-rerun \
  --purge \
  --build-timeout-mins 20 \
  --run-timeout-mins 5 \
  -v l \
  2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: usbdev_rxenable_out_conditional ... PASS"
else
  echo "TEST: usbdev_rxenable_out_conditional ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
