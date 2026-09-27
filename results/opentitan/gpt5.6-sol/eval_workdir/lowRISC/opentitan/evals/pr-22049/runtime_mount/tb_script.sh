#!/bin/bash
set -uo pipefail

cd /home/opentitan || exit 1

TEST_NAME="i2c_host_may_nack"
TB_ROOT="/home/opentitan/.tb_i2c_host_may_nack"
RUN_LOG="${TB_ROOT}/run.log"
mkdir -p "${TB_ROOT}"
RESULT_EMITTED=0

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
  RESULT_EMITTED=1
}

finalize_results() {
  local rc=$?
  if [ "${RESULT_EMITTED}" -eq 0 ]; then
    if [ "${rc}" -eq 0 ]; then
      emit_result "PASS"
    else
      emit_result "FAIL"
    fi
  fi
}

trap finalize_results EXIT

python - <<'PY'
from pathlib import Path
import sys


def replace_once(path_str: str, old: str, new: str, alternate: str | None = None) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if new in text:
        return
    if old not in text:
        if alternate and alternate in text:
            return
        raise RuntimeError(f"unable to patch {path}: missing anchor")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")


def insert_after(path_str: str, anchor: str, insertion: str, alternate: str | None = None) -> None:
    path = Path(path_str)
    text = path.read_text(encoding="utf-8")
    if insertion.strip() in text:
        return
    if alternate and alternate in text:
        return
    if anchor not in text:
        raise RuntimeError(f"unable to patch {path}: missing insertion anchor")
    path.write_text(text.replace(anchor, anchor + insertion, 1), encoding="utf-8")


def write_file(path_str: str, content: str) -> None:
    path = Path(path_str)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")


try:
    insert_after(
        "hw/dv/sv/i2c_agent/i2c_agent.core",
        "      - seq_lib/i2c_target_base_seq.sv: {is_include_file: true}\n",
        "      - seq_lib/i2c_target_may_nack_seq.sv: {is_include_file: true}\n",
    )
    replace_once(
        "hw/dv/sv/i2c_agent/i2c_agent_pkg.sv",
        "    None, DevAck, RdData, WrData,\n",
        "    None, DevAck, DevNack, RdData, WrData,\n",
    )
    replace_once(
        "hw/dv/sv/i2c_agent/i2c_driver.sv",
        "      end\n      RdData: begin\n",
        "      end\n      DevNack: begin\n        cfg.vif.device_send_nack(cfg.timing_cfg);\n      end\n      RdData: begin\n",
    )
    replace_once(
        "hw/dv/sv/i2c_agent/i2c_if.sv",
        "    @(negedge sda_o && scl_o);\n",
        "    // Handle both ACK and NACK responses from the target.\n",
        "    // @(negedge sda_o && scl_o);\n",
    )
    insert_after(
        "hw/dv/sv/i2c_agent/i2c_if.sv",
        "  endtask: device_send_ack\n",
        "\n  task automatic device_send_nack(ref timing_cfg_t tc);\n    device_send_bit(tc, 1'b1, 1'b0);\n  endtask: device_send_nack\n",
        "  task automatic device_send_nack(ref timing_cfg_t tc);\n",
    )
    insert_after(
        "hw/dv/sv/i2c_agent/seq_lib/i2c_seq_list.sv",
        "`include \"i2c_target_base_seq.sv\"\n",
        "`include \"i2c_target_may_nack_seq.sv\"\n",
    )
    write_file(
        "hw/dv/sv/i2c_agent/seq_lib/i2c_target_may_nack_seq.sv",
        """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

// Drive a deterministic NACK on the first data-byte ACK after the address phase.
class i2c_target_may_nack_seq extends i2c_base_seq;
  `uvm_object_utils(i2c_target_may_nack_seq)
  `uvm_object_new

  virtual task body();
    case (cfg.if_mode)
      Device: send_device_mode_txn();
      Host:    `uvm_fatal(`gfn, "This sequence is for the agent in TARGET-Mode only!")
      default: `uvm_fatal(`gfn, "Invalid cfg.if_mode!")
    endcase
  endtask : body

  virtual task send_device_mode_txn();
    bit [7:0] rdata;
    int ack_count = 0;

    forever begin
      p_sequencer.req_analysis_fifo.get(req);
      if (req.drv_type == RdData) begin
        `DV_CHECK_STD_RANDOMIZE_FATAL(rdata)
        req.rdata = rdata;
      end
      if (req.drv_type == DevAck) begin
        ack_count++;
        if (ack_count == 2) begin
          `uvm_info(`gfn, "Converting the first data ACK into a NACK.", UVM_LOW)
          req.drv_type = DevNack;
        end
      end
      start_item(req);
      finish_item(req);
    end
  endtask

endclass : i2c_target_may_nack_seq
""",
    )

    insert_after(
        "hw/ip/i2c/dv/env/i2c_env.core",
        "      - seq_lib/i2c_glitch_vseq.sv: {is_include_file: true}\n",
        "      - seq_lib/i2c_host_may_nack_vseq.sv: {is_include_file: true}\n",
    )
    replace_once(
        "hw/ip/i2c/dv/env/seq_lib/i2c_base_vseq.sv",
        "    if (bit'(get_field_val(ral.intr_state.tx_stretch, intr_clear))) begin\n      `uvm_info(`gfn, \"\\n  clearing tx_stretch\", UVM_DEBUG)\n    end\n\n    `DV_CHECK_MEMBER_RANDOMIZE_FATAL(clear_intr_dly)\n",
        "    if (bit'(get_field_val(ral.intr_state.tx_stretch, intr_clear))) begin\n      `uvm_info(`gfn, \"\\n  clearing tx_stretch\", UVM_DEBUG)\n    end\n    if (bit'(get_field_val(ral.intr_state.nak, intr_clear))) begin\n      cfg.clk_rst_vif.wait_clks(1_000);\n      `uvm_info(`gfn, \"Clearing 'NAK' interrupt after a modeled software delay.\", UVM_DEBUG)\n    end\n\n    `DV_CHECK_MEMBER_RANDOMIZE_FATAL(clear_intr_dly)\n",
        "      cfg.clk_rst_vif.wait_clks(1_000);\n",
    )
    write_file(
        "hw/ip/i2c/dv/env/seq_lib/i2c_host_may_nack_vseq.sv",
        """// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class i2c_host_may_nack_vseq extends i2c_rx_tx_vseq;
  `uvm_object_utils(i2c_host_may_nack_vseq)
  `uvm_object_new

  virtual task pre_start();
    super.pre_start();
    expected_intr[Nak] = 1;
    expected_intr[CmdComplete] = 1;
  endtask

  virtual task i2c_init(if_mode_e mode = Host);
    super.i2c_init(mode);
    ral.intr_enable.fmt_threshold.set(1'b0);
    ral.intr_enable.tx_threshold.set(1'b0);
    ral.intr_enable.sda_interference.set(1'b0);
    ral.intr_enable.scl_interference.set(1'b0);
    ral.intr_enable.sda_unstable.set(1'b0);
    ral.intr_enable.stretch_timeout.set(1'b0);
    csr_update(ral.intr_enable);
  endtask

  virtual task agent_init(if_mode_e mode = Device);
    i2c_target_may_nack_seq may_nack_seq;

    case (mode)
      Device: begin
        `uvm_create_obj(i2c_target_may_nack_seq, may_nack_seq)
        fork
          may_nack_seq.start(p_sequencer.i2c_sequencer_h);
        join_none
      end
      Host:    `uvm_fatal(`gfn, "This vseq requires the agent to be in TARGET-Mode!")
      default: `uvm_fatal(`gfn, "Invalid 'if_mode'!")
    endcase
  endtask : agent_init

  virtual task body();
    i2c_item addr_item = new("addr_item");
    i2c_item data_item = new("data_item");
    bit [7:0] tx_data[3] = '{8'h11, 8'h22, 8'h33};
    bit [TL_DW-1:0] fmt_lvl;
    bit [TL_DW-1:0] hostidle;
    bit [TL_DW-1:0] fmtempty;

    initialization();
    `DV_CHECK_RANDOMIZE_FATAL(this)

    rw_bit = 1'b0;
    addr = target_addr0;
    get_timing_values();
    program_registers();

    addr_item.start = 1'b1;
    addr_item.stop  = 1'b0;
    addr_item.read  = 1'b0;
    addr_item.rcont = 1'b0;
    addr_item.nakok = 1'b0;
    addr_item.fbyte = {addr[6:0], 1'b0};
    program_format_flag(addr_item, "Programming write address", 1);

    foreach (tx_data[i]) begin
      data_item = new($sformatf("data_item_%0d", i));
      data_item.start = 1'b0;
      data_item.stop  = (i == 2);
      data_item.read  = 1'b0;
      data_item.rcont = 1'b0;
      data_item.nakok = 1'b0;
      data_item.fbyte = tx_data[i];
      program_format_flag(data_item, $sformatf("Programming write data %0d", i), 1);
    end

    `DV_WAIT(cfg.intr_vif.pins[Nak], "Expected the DUT to raise the nak interrupt.",
             cfg.long_spinwait_timeout_ns, `gfn)
    cfg.clk_rst_vif.wait_clks(1_000);

    csr_rd(.ptr(ral.host_fifo_status.fmtlvl), .value(fmt_lvl), .backdoor(1'b1));
    csr_rd(.ptr(ral.status.hostidle), .value(hostidle));
    csr_rd(.ptr(ral.status.fmtempty), .value(fmtempty));

    `DV_CHECK_GT(fmt_lvl, 0)
    `DV_CHECK_EQ(hostidle, 0)
    `DV_CHECK_EQ(fmtempty, 0)

    clear_interrupt(Nak);
    wait_host_for_idle();
    process_interrupts();
  endtask : body

endclass : i2c_host_may_nack_vseq
""",
    )
    insert_after(
        "hw/ip/i2c/dv/env/seq_lib/i2c_vseq_list.sv",
        "`include \"i2c_host_mode_toggle_vseq.sv\"\n",
        "`include \"i2c_host_may_nack_vseq.sv\"\n",
    )
    insert_after(
        "hw/ip/i2c/dv/i2c_sim_cfg.hjson",
        "    {\n      name: \"i2c_host_mode_toggle\"\n      uvm_test_seq: \"i2c_host_mode_toggle_vseq\"\n      run_timeout_mins: 10\n    }\n",
        "    {\n      name: \"i2c_host_may_nack\"\n      uvm_test_seq: \"i2c_host_may_nack_vseq\"\n      run_timeout_mins: 10\n    }\n",
    )
except Exception as err:
    print(err, file=sys.stderr)
    sys.exit(1)
PY
patch_rc=$?
if [ "${patch_rc}" -ne 0 ]; then
  emit_result "FAIL"
  exit "${patch_rc}"
fi

export PATH="/tools/riscv/bin:/tools/verible/bin:${PATH}"

timeout 1800 ./util/dvsim/dvsim.py \
  hw/ip/i2c/dv/i2c_sim_cfg.hjson \
  -i "${TEST_NAME}" \
  -t vcs \
  -r 1 \
  --fixed-seed 1 \
  --build-seed 1 \
  --scratch-root "${TB_ROOT}/scratch" \
  2>&1 | tee "${RUN_LOG}"
rc=${PIPESTATUS[0]}

if [ "${rc}" -eq 0 ]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit "${rc}"
