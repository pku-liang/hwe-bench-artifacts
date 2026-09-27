#!/bin/bash
cd /home/opentitan
set +e
set -u
set -o pipefail

TEST_NAME="edn_disable_auto_req_mode_fifo_clear"
SCRATCH_ROOT="/home/opentitan/.tb_edn_disable_auto_req_mode_fifo_clear"
RUN_LOG="/home/opentitan/.tb_edn_disable_auto_req_mode_fifo_clear.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

inject_dv_runtime_check() {
  /opt/micromamba/envs/opentitan/bin/python - <<'PY'
from pathlib import Path


def replace_once(path_str: str, old: str, new: str, marker: str) -> None:
    path = Path(path_str)
    text = path.read_text()
    if marker in text:
        print(f"[INFO] {path.name}: marker already present")
        return
    if old not in text:
        raise SystemExit(f"[ERROR] pattern not found in {path}")
    path.write_text(text.replace(old, new, 1))
    print(f"[INFO] {path.name}: updated")


def remove_once(path_str: str, old: str) -> None:
    path = Path(path_str)
    text = path.read_text()
    if old not in text:
        print(f"[INFO] {path.name}: removal already applied")
        return
    path.write_text(text.replace(old, "", 1))
    print(f"[INFO] {path.name}: removed legacy block")


replace_once(
    "/home/opentitan/hw/ip/edn/dv/env/edn_env_cfg.sv",
    """  bit abort_sw_cmd = 0;
  bit backdoor_disable = 1'b0;

  int min_auto_reseeds = 2;
""",
    """  bit abort_sw_cmd = 0;
  bit backdoor_disable = 1'b0;
  bit base_vseq_edn_enabled = 1'b0;

  int min_auto_reseeds = 2;
""",
    "bit base_vseq_edn_enabled = 1'b0;",
)

replace_once(
    "/home/opentitan/hw/ip/edn/dv/env/seq_lib/edn_base_vseq.sv",
    """    csr_update(.csr(ral.ctrl));

    // If set_regwen is set, write random value to the EDN, and expect the write won't be taken.
""",
    """    csr_update(.csr(ral.ctrl));
    // Signal that the EDN has been enabled for the first time.
    cfg.base_vseq_edn_enabled = 1'b1;

    // If set_regwen is set, write random value to the EDN, and expect the write won't be taken.
""",
    "cfg.base_vseq_edn_enabled = 1'b1;",
)

replace_once(
    "/home/opentitan/hw/ip/edn/dv/env/edn_scoreboard.sv",
    """  // indicator bit, 1'b1 if in boot_req_mode and generate cmd has been sent
  bit boot_gen_cmd_sent = 1'b0;
  // counter to keep track of additional data
  int clen_cntr = 0;
""",
    """  // indicator bit, 1'b1 if in boot_req_mode and generate cmd has been sent
  bit boot_gen_cmd_sent = 1'b0;
  // Indicator bit that equals 1'b1 if a backdoor disable has happened and
  // the cmd FIFOs have been cleared.
  bit backdoor_disable_fifo_clr = 1'b0;
  // counter to keep track of additional data
  int clen_cntr = 0;
""",
    "bit backdoor_disable_fifo_clr = 1'b0;",
)

replace_once(
    "/home/opentitan/hw/ip/edn/dv/env/edn_scoreboard.sv",
    """  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
  endfunction

  task run_phase(uvm_phase phase);
""",
    """  function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
  endfunction

  function void check_fifo_clr_needed();
    // Check if a backdoor disable has happened and the FIFOs haven't been cleared yet.
    if (cfg.backdoor_disable && !backdoor_disable_fifo_clr) begin
      backdoor_disable_fifo_clr = 1'b1;
      reseed_cmd_q.delete();
      generate_cmd_q.delete();
    end
  endfunction

  task run_phase(uvm_phase phase);
""",
    "function void check_fifo_clr_needed();",
)

replace_once(
    "/home/opentitan/hw/ip/edn/dv/env/edn_scoreboard.sv",
    """        // reset fifos if cmd_fifo_rst is true
        if (write && (edn_ctrl.cmd_fifo_rst.q == MuBi4True)) begin
""",
    """        // Reset fifos if cmd_fifo_rst is true or if EDN is being disabled.
        if (write && (edn_ctrl.cmd_fifo_rst.q == MuBi4True ||
                      (edn_ctrl.edn_enable.q == MuBi4False &&
                       edn_ctrl_pre.edn_enable.q == MuBi4True))) begin
""",
    "edn_ctrl.edn_enable.q == MuBi4False &&",
)

replace_once(
    "/home/opentitan/hw/ip/edn/dv/env/edn_scoreboard.sv",
    """          if ((edn_ctrl_pre.edn_enable.q != MuBi4True) || (cfg.backdoor_disable)) begin
            clen_cntr = 0;
            reqs_between_reseeds_ctr = 32'b0;
            cfg.backdoor_disable = 1'b0;
            instantiated = 1'b0;
            boot_gen_cmd_sent = 1'b0;
            sw_cmd_req_q.delete();

            // clear auto mode fifos if Main_SM enters SW_Port_Mode
            if (edn_ctrl.boot_req_mode.q != MuBi4True &&
                edn_ctrl.auto_req_mode.q != MuBi4True) begin
              reseed_cmd_q.delete();
              generate_cmd_q.delete();
            end
""",
    """          if ((edn_ctrl_pre.edn_enable.q != MuBi4True) || (cfg.backdoor_disable)) begin
            clen_cntr = 0;
            reqs_between_reseeds_ctr = 32'b0;
            instantiated = 1'b0;
            boot_gen_cmd_sent = 1'b0;
            sw_cmd_req_q.delete();

            // Clear the auto mode FIFOs if Main_SM enters SW_Port_Mode or if the EDN has been
            // disabled via backdoor and the FIFOs haven't been cleared yet.
            if ((edn_ctrl.boot_req_mode.q != MuBi4True && edn_ctrl.auto_req_mode.q != MuBi4True) ||
                (cfg.backdoor_disable && !backdoor_disable_fifo_clr)) begin
              reseed_cmd_q.delete();
              generate_cmd_q.delete();
            end
            // We can reset the indicator bits since the backdoor disable is now accounted for.
            cfg.backdoor_disable = 1'b0;
            backdoor_disable_fifo_clr = 1'b0;
""",
    "backdoor_disable && !backdoor_disable_fifo_clr",
)

remove_once(
    "/home/opentitan/hw/ip/edn/dv/env/edn_scoreboard.sv",
    """        // currently FIFOs aren't cleared when EDN is disabled.
        // Uncomment based on decision in #19653
        // reseed_cmd_q.delete();
        // generate_cmd_q.delete();

""",
)

replace_once(
    "/home/opentitan/hw/ip/edn/dv/env/edn_scoreboard.sv",
    """      "generate_cmd": begin
        if (addr_phase_write) begin
          generate_cmd_q.push_back(item.a_data);
        end
      end
""",
    """      "generate_cmd": begin
        if (addr_phase_write) begin
          check_fifo_clr_needed();
          generate_cmd_q.push_back(item.a_data);
        end
      end
""",
    'check_fifo_clr_needed();\n          generate_cmd_q.push_back(item.a_data);',
)

replace_once(
    "/home/opentitan/hw/ip/edn/dv/env/edn_scoreboard.sv",
    """      "reseed_cmd": begin
        if (addr_phase_write) begin
          reseed_cmd_q.push_back(item.a_data);
        end
      end
""",
    """      "reseed_cmd": begin
        if (addr_phase_write) begin
          check_fifo_clr_needed();
          reseed_cmd_q.push_back(item.a_data);
        end
      end
""",
    'check_fifo_clr_needed();\n          reseed_cmd_q.push_back(item.a_data);',
)

vseq_path = "/home/opentitan/hw/ip/edn/dv/env/seq_lib/edn_disable_auto_req_mode_vseq.sv"
replace_once(
    vseq_path,
    """  task disable_edn(bit backdoor);
    bit [TL_DW-1:0] ctrl_val;

    // Write EDN's control CSR.
    ctrl_val = {MuBi4False, MuBi4True, MuBi4False, MuBi4False};

    if (!backdoor) begin
      wait_no_outstanding_access();
    end else begin
      cfg.backdoor_disable = 1'b1; // Notify scoreboard of backdoor disable
    end

    csr_wr(.ptr(ral.ctrl), .value(ctrl_val), .backdoor(backdoor), .predict(backdoor));

    // Let CSRNG agent know that EDN is disabled.
    cfg.edn_vif.drive_edn_disable(1);
  endtask

  task randomly_disable_edn();
""",
    """  task disable_edn(bit backdoor);
    bit [TL_DW-1:0] ctrl_val;

    // Write EDN's control CSR.
    ctrl_val = {MuBi4False, MuBi4True, MuBi4False, MuBi4False};

    if (!backdoor) begin
      wait_no_outstanding_access();
    end else begin
      cfg.backdoor_disable = 1'b1; // Notify scoreboard of backdoor disable
    end

    csr_wr(.ptr(ral.ctrl), .value(ctrl_val), .backdoor(backdoor), .predict(backdoor));

    // Let CSRNG agent know that EDN is disabled.
    cfg.edn_vif.drive_edn_disable(1);
  endtask

  task check_auto_cmd_fifos_cleared();
    string rescmd_depth_path, gencmd_depth_path, cmd_fifo_cnt_path;
    uvm_hdl_data_t val;
    logic [3:0] depth_val;

    csr_spinwait(.ptr(ral.main_sm_state), .exp_data(edn_pkg::Idle), .backdoor(1'b1));
    cfg.clk_rst_vif.wait_n_clks(2);

    rescmd_depth_path = {cfg.edn_vif.core_path, ".sfifo_rescmd_depth"};
    gencmd_depth_path = {cfg.edn_vif.core_path, ".sfifo_gencmd_depth"};
    cmd_fifo_cnt_path = {cfg.edn_vif.core_path, ".cmd_fifo_cnt_q"};

    `DV_CHECK(uvm_hdl_read(rescmd_depth_path, val))
    depth_val = val[3:0];
    `DV_CHECK_EQ_FATAL(depth_val, 0,
                       $sformatf("Expected reseed FIFO depth to clear after disable, got 0x%0h",
                                 depth_val))
    `DV_CHECK(uvm_hdl_read(gencmd_depth_path, val))
    depth_val = val[3:0];
    `DV_CHECK_EQ_FATAL(depth_val, 0,
                       $sformatf("Expected generate FIFO depth to clear after disable, got 0x%0h",
                                 depth_val))
    `DV_CHECK(uvm_hdl_read(cmd_fifo_cnt_path, val))
    depth_val = val[3:0];
    `DV_CHECK_EQ_FATAL(depth_val, 0,
                       $sformatf("Expected cmd_fifo_cnt_q to clear after disable, got 0x%0h",
                                 depth_val))
  endtask

  task randomly_disable_edn();
""",
    "task check_auto_cmd_fifos_cleared();",
)

path = Path(vseq_path)
text = path.read_text()
old_base = """        // Wait for EDN to come out of reset.
        wait(cfg.clk_rst_vif.rst_n);
        // Disable EDN after a random number of cycles or in a random state.
        randomly_disable_edn();
        // Abort any open SW commands and wait for CSR accesses to complete, as simply killing their
        // thread would create problems later due to unterminated accesses.
        cfg.abort_sw_cmd = 1;
"""
old_fix = """        // Wait for EDN to come out of reset.
        wait(cfg.clk_rst_vif.rst_n);
        // Wait for the EDN to be enabled.
        wait(cfg.base_vseq_edn_enabled);
        // Disable EDN after a random number of cycles or in a random state.
        randomly_disable_edn();
        // Abort any open SW commands and wait for CSR accesses to complete, as simply killing their
        // thread would create problems later due to unterminated accesses.
        cfg.abort_sw_cmd = 1;
"""
new_common = """        // Wait for EDN to come out of reset.
        wait(cfg.clk_rst_vif.rst_n);
        // Wait for the EDN to be enabled.
        wait(cfg.base_vseq_edn_enabled);
        // Disable EDN after a random number of cycles or in a random state.
        randomly_disable_edn();
        check_auto_cmd_fifos_cleared();
        // Abort any open SW commands and wait for CSR accesses to complete, as simply killing their
        // thread would create problems later due to unterminated accesses.
        cfg.abort_sw_cmd = 1;
"""
if "check_auto_cmd_fifos_cleared();" not in text:
    raise SystemExit(f"[ERROR] helper insertion failed in {vseq_path}")
if new_common not in text:
    if old_fix in text:
        text = text.replace(old_fix, new_common, 1)
    elif old_base in text:
        text = text.replace(old_base, new_common, 1)
    else:
        raise SystemExit(f"[ERROR] pre_start block not found in {vseq_path}")
    path.write_text(text)
    print(f"[INFO] {path.name}: pre_start block updated")
else:
    print(f"[INFO] {path.name}: pre_start block already updated")

remove_once(
    vseq_path,
    """        // TODO: Remove the following lines resetting the FIFOs based on decision in #19653.
        // Reset cmd FIFO to prevent FIFO from overflowing after re-enabling EDN.
        csr_wr(.ptr(ral.ctrl.cmd_fifo_rst), .value(MuBi4True));
        csr_wr(.ptr(ral.ctrl.cmd_fifo_rst), .value(MuBi4False));
""",
)
PY
}

inject_dv_runtime_check
rc=$?
if [ "$rc" -ne 0 ]; then
  emit_result "FAIL"
  exit "$rc"
fi

rm -rf "$SCRATCH_ROOT"
{
  timeout 1800 ./util/dvsim/dvsim.py hw/ip/edn/dv/edn_sim_cfg.hjson \
    -i edn_disable_auto_req_mode \
    -t vcs \
    --local -mp 1 \
    --fixed-seed 1 --build-seed 1 \
    --no-rerun \
    --build-timeout-mins 25 \
    --run-timeout-mins 5 \
    --scratch-root "$SCRATCH_ROOT" \
    --proj-root /home/opentitan \
    --branch tb_edn_fifo_clear
} 2>&1 | tee "$RUN_LOG"
rc=${PIPESTATUS[0]}

if [ "$rc" -eq 0 ]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi
exit "$rc"
