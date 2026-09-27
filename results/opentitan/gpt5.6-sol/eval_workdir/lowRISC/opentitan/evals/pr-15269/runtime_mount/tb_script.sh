#!/bin/bash
cd /home/opentitan || exit 1
set +e
set -o pipefail

TB_ROOT=/home/opentitan/.tb_spi_device_tpm_targeted
LOG="$TB_ROOT/dvsim_stdout.log"
SEQ_FILE=/home/opentitan/hw/ip/spi_device/dv/env/seq_lib/spi_device_tpm_read_hw_reg_vseq.sv
mkdir -p "$TB_ROOT"

cat > "$SEQ_FILE" <<'SV'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class spi_device_tpm_read_hw_reg_vseq extends spi_device_tpm_base_vseq;
  `uvm_object_utils(spi_device_tpm_read_hw_reg_vseq)
  `uvm_object_new

  constraint num_trans_c {
    num_trans == 1;
  }

  virtual task body();
    bit [7:0] returned_bytes[$];

    tpm_init(.mode(TpmFifoMode), .is_hw_return(1));
    ral.tpm_rid.set(8'h10);
    csr_update(.csr(ral.tpm_rid));
    cfg.clk_rst_vif.wait_clks(5);

    spi_host_xfer_tpm_item(.write(0),
                           .tpm_size(1),
                           .addr(24'hD4_0F05),
                           .payload_q(returned_bytes));
  endtask : body

endclass : spi_device_tpm_read_hw_reg_vseq
SV

python util/dvsim/dvsim.py hw/ip/spi_device/dv/spi_device_sim_cfg.hjson \
  -i spi_device_tpm_read_hw_reg \
  -t vcs \
  --local -mp 1 \
  --build-seed 1 \
  --fixed-seed 1 \
  -r 1 \
  -sr "$TB_ROOT" \
  --purge \
  --verbose 2>&1 | tee "$LOG"
rc=${PIPESTATUS[0]}

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: spi_device_tpm_read_hw_reg_seed1 ... PASS"
else
  echo "TEST: spi_device_tpm_read_hw_reg_seed1 ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
