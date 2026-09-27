#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME="edn_disable_auto_req_xcheck"
RUN_ROOT="/home/opentitan/.tb_edn_disable_auto_req_xcheck"

mkdir -p "$RUN_ROOT"
rm -rf "$RUN_ROOT"/*

cat > hw/ip/edn/dv/env/seq_lib/edn_disable_vseq.sv <<'SVEOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class edn_disable_vseq extends edn_base_vseq;
  `uvm_object_utils(edn_disable_vseq)
  `uvm_object_new

  localparam string SendGencmdQPath = "tb.dut.u_edn_core.send_gencmd_q";
  localparam string BootWrCmdGenfifoPath = "tb.dut.u_edn_core.boot_wr_cmd_genfifo";
  localparam string GenerateCmdLoadPath = "tb.dut.u_edn_core.generate_cmd_load";
  localparam string GenerateCmdBusPath = "tb.dut.u_edn_core.generate_cmd_bus";
  localparam string AutoReqModeBusyPath = "tb.dut.u_edn_core.auto_req_mode_busy";
  localparam string SendGenCmdEnablePath = "tb.dut.u_edn_core.edn_enable_fo[14]";
  localparam string GencmdPushPath = "tb.dut.u_edn_core.sfifo_gencmd_push";
  localparam string GencmdWdataPath = "tb.dut.u_edn_core.sfifo_gencmd_wdata";

  task pre_start();
    do_edn_init = 0;
    do_dut_shutdown = 0;
    super.pre_start();
  endtask

  task automatic force_disable_window_and_check();
    uvm_hdl_data_t zero_val, one_val, x_val, push_val, wdata_val;

    zero_val = '0;
    one_val = '0;
    one_val[0] = 1'b1;
    x_val = 'x;

    // Recreate the issue-reported post-disable condition:
    // send_gencmd_q is still asserted while the SendGenCmd enable fanout has dropped.
    `DV_CHECK(uvm_hdl_force(SendGencmdQPath, one_val))
    `DV_CHECK(uvm_hdl_force(BootWrCmdGenfifoPath, zero_val))
    `DV_CHECK(uvm_hdl_force(GenerateCmdLoadPath, zero_val))
    `DV_CHECK(uvm_hdl_force(AutoReqModeBusyPath, zero_val))
    `DV_CHECK(uvm_hdl_force(GenerateCmdBusPath, x_val))
    `DV_CHECK(uvm_hdl_force(SendGenCmdEnablePath, zero_val))

    #1ps;
    `DV_CHECK(uvm_hdl_read(GencmdPushPath, push_val))
    `DV_CHECK(uvm_hdl_read(GencmdWdataPath, wdata_val))

    if (push_val[0] === 1'b1 && $isunknown(wdata_val[31:0])) begin
      `uvm_fatal(`gfn, $sformatf(
          "Observed X pushed into gencmd FIFO while SendGenCmd enable is low: push=%b wdata=%h",
          push_val[0], wdata_val[31:0]))
    end

    `uvm_info(`gfn, $sformatf(
        "No illegal post-disable gencmd FIFO push observed: push=%b wdata=%h",
        push_val[0], wdata_val[31:0]), UVM_LOW)

    `DV_CHECK(uvm_hdl_release(SendGencmdQPath))
    `DV_CHECK(uvm_hdl_release(BootWrCmdGenfifoPath))
    `DV_CHECK(uvm_hdl_release(GenerateCmdLoadPath))
    `DV_CHECK(uvm_hdl_release(AutoReqModeBusyPath))
    `DV_CHECK(uvm_hdl_release(GenerateCmdBusPath))
    `DV_CHECK(uvm_hdl_release(SendGenCmdEnablePath))
  endtask

  task body();
    super.body();
    cfg.clk_rst_vif.wait_clks(5);
    force_disable_window_and_check();
    cfg.clk_rst_vif.wait_clks(5);
  endtask

  virtual task post_start();
    // Keep teardown empty to avoid unrelated register traffic after the focused check above.
  endtask

endclass
SVEOF

cat > hw/ip/edn/dv/tests/edn_disable_test.sv <<'SVEOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class edn_disable_test extends edn_base_test;

  `uvm_component_utils(edn_disable_test)
  `uvm_component_new

  function void configure_env();
    super.configure_env();

    cfg.en_scb = 0;
    cfg.boot_req_mode_pct = 0;
    cfg.auto_req_mode_pct = 0;
    cfg.min_num_boot_reqs = 1;
    cfg.max_num_boot_reqs = 1;
    cfg.min_num_ep_reqs   = 1;
    cfg.max_num_ep_reqs   = 1;
    cfg.force_disable_pct = 0;

    cfg.m_csrng_agent_cfg.cmd_zero_delays = 1;
    cfg.m_csrng_agent_cfg.min_cmd_ack_dly = 0;
    cfg.m_csrng_agent_cfg.max_cmd_ack_dly = 0;
    cfg.m_csrng_agent_cfg.min_genbits_dly = 0;
    cfg.m_csrng_agent_cfg.max_genbits_dly = 0;
    cfg.m_csrng_agent_cfg.min_cmd_rdy_dly = 0;
    cfg.m_csrng_agent_cfg.max_cmd_rdy_dly = 0;

    `DV_CHECK_RANDOMIZE_FATAL(cfg)

    cfg.num_endpoints = 1;

    `uvm_info(`gfn, $sformatf("%s", cfg.convert2string()), UVM_HIGH)
  endfunction
endclass : edn_disable_test
SVEOF

set +e
./util/dvsim/dvsim.py hw/ip/edn/dv/edn_sim_cfg.hjson \
  -i edn_disable \
  -t vcs \
  --local \
  --fixed-seed 1 \
  --build-seed 1 \
  --scratch-root "$RUN_ROOT" \
  --branch "$TEST_NAME" \
  --max-parallel 1 \
  --purge \
  --no-rerun
rc=$?
set -e

last_run_log="$(find "$RUN_ROOT" -path '*/latest/run.log' | head -n 1 || true)"
if [[ -n "$last_run_log" && -f "$last_run_log" ]]; then
  echo
  echo "[INFO] Last run log: $last_run_log"
  tail -n 80 "$last_run_log"
fi

echo "HWE_BENCH_RESULTS_START"
if [[ "$rc" -eq 0 ]]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
