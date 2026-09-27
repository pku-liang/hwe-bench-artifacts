#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME=spi_device_busy_block

emit_result() {
  local rc=$1
  echo "HWE_BENCH_RESULTS_START"
  if [[ ${rc} -eq 0 ]]; then
    echo "TEST: ${TEST_NAME} ... PASS"
  else
    echo "TEST: ${TEST_NAME} ... FAIL"
  fi
  echo "HWE_BENCH_RESULTS_END"
}

trap 'rc=$?; emit_result "${rc}"; exit "${rc}"' EXIT

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Keep toolchain and Verible on PATH if the shell has not sourced them yet.
  source /etc/opentitan_tools_path.sh
fi

WORKDIR=/home/opentitan/.tb_spi_device_busy_block
SEQ_FILE="${WORKDIR}/spi_device_pass_busy_block_vseq.sv"
SIM_CFG="${WORKDIR}/spi_device_busy_block_sim_cfg.hjson"
VSEQ_LIST=hw/ip/spi_device/dv/env/seq_lib/spi_device_vseq_list.sv
LOG_DIR="${WORKDIR}/logs"

rm -rf "${WORKDIR}"
mkdir -p "${LOG_DIR}"

cat > "${SEQ_FILE}" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class spi_device_pass_busy_block_vseq extends spi_device_pass_base_vseq;
  `uvm_object_utils(spi_device_pass_busy_block_vseq)
  `uvm_object_new

  localparam bit [7:0] PassCmd = 8'hA5;
  localparam bit [23:0] PassAddr = 24'h123456;
  localparam string PassEnPath = "tb.pass_out.passthrough_en";

  virtual task body();
    bit [31:0] device_word_rsp;
    bit [31:0] address_command;
    uvm_hdl_data_t pass_en;
    int unsigned cmd_info_idx;

    spi_device_passthrough_init();
    cfg.clk_rst_vif.wait_clks(20);

    `DV_CHECK_FATAL(uvm_hdl_check_path(PassEnPath))
    `DV_CHECK_FATAL(uvm_hdl_read(PassEnPath, pass_en))
    `DV_CHECK_EQ(pass_en[0], 1'b1, "Passthrough should start enabled")

    cmd_info_idx = spi_device_pkg::CmdInfoReserveStart;
    ral.cmd_info[cmd_info_idx].valid.set(1'b1);
    ral.cmd_info[cmd_info_idx].opcode.set(PassCmd);
    ral.cmd_info[cmd_info_idx].addr_mode.set(Addr3B);
    ral.cmd_info[cmd_info_idx].addr_swap_en.set(1'b0);
    ral.cmd_info[cmd_info_idx].mbyte_en.set(1'b0);
    ral.cmd_info[cmd_info_idx].dummy_en.set(1'b0);
    ral.cmd_info[cmd_info_idx].dummy_size.set('0);
    ral.cmd_info[cmd_info_idx].payload_en.set(4'b0001);
    ral.cmd_info[cmd_info_idx].payload_dir.set(PayloadIn);
    ral.cmd_info[cmd_info_idx].payload_swap_en.set(1'b0);
    ral.cmd_info[cmd_info_idx].upload.set(1'b1);
    ral.cmd_info[cmd_info_idx].busy.set(1'b1);
    csr_update(.csr(ral.cmd_info[cmd_info_idx]));

    order_cmd_bits(PassCmd, PassAddr, address_command);
    spi_host_xfer_word(address_command, device_word_rsp);

    cfg.clk_rst_vif.wait_clks(50);
    csr_rd_check(.ptr(ral.flash_status), .compare_value(32'h1));

    `DV_CHECK_FATAL(uvm_hdl_read(PassEnPath, pass_en))
    `DV_CHECK_EQ(pass_en[0], 1'b0, "Passthrough must be blocked while BUSY is set")
  endtask
endclass
EOF

if ! grep -Fq 'spi_device_pass_busy_block_vseq.sv' "${VSEQ_LIST}"; then
  printf '\n`include "%s"\n' "${SEQ_FILE}" >> "${VSEQ_LIST}"
fi

python - <<'PY'
from pathlib import Path

src = Path("/home/opentitan/hw/ip/spi_device/dv/spi_device_sim_cfg.hjson")
dst = Path("/home/opentitan/.tb_spi_device_busy_block/spi_device_busy_block_sim_cfg.hjson")
text = src.read_text(encoding="utf-8")
needle = """    {\n      name: spi_device_pass_cmd_filtering\n      uvm_test_seq: spi_device_pass_cmd_filtering_vseq\n    }\n"""
replacement = needle + """\n    {\n      name: spi_device_busy_block\n      uvm_test_seq: spi_device_pass_busy_block_vseq\n    }\n"""
if needle not in text:
    raise SystemExit("Unable to find spi_device_pass_cmd_filtering test entry")
dst.write_text(text.replace(needle, replacement, 1), encoding="utf-8")
PY

set +e
timeout 1800 python util/dvsim/dvsim.py "${SIM_CFG}" \
  -i spi_device_busy_block \
  -t vcs \
  --fixed-seed 1 \
  --max-parallel 1 \
  --local \
  --purge \
  --branch tb_spi_device_busy_block \
  --scratch-root "${WORKDIR}/scratch" \
  --run-opts +test_timeout_ns=1500000000 \
  --run-opts +drain_time_ns=1000 \
  2>&1 | tee "${LOG_DIR}/dvsim.log"
rc=${PIPESTATUS[0]}
set -e

exit "${rc}"
