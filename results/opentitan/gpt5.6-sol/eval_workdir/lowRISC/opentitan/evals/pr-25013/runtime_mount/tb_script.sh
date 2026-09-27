#!/bin/bash
set -euo pipefail

cd /home/opentitan

TB_DIR=/home/opentitan/.tb_pwrmgr_ext_reset
BUILD_ROOT="$TB_DIR/build"
CORE_NAME=lowrisc:dv:tbgen_pwrmgr_fsm_test:0.1

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR/rtl" "$TB_DIR/tb"

cp hw/top_earlgrey/ip_autogen/pwrmgr/rtl/pwrmgr_reg_pkg.sv "$TB_DIR/rtl/"
cp hw/top_earlgrey/ip_autogen/pwrmgr/rtl/pwrmgr_pkg.sv "$TB_DIR/rtl/"

python3 - <<'PY'
from pathlib import Path

from mako.template import Template

repo = Path("/home/opentitan")
tb_dir = repo / ".tb_pwrmgr_ext_reset"
rtl_dir = tb_dir / "rtl"
tb_subdir = tb_dir / "tb"

plain_src = repo / "hw/ip_templates/pwrmgr/rtl/pwrmgr_fsm.sv"
template_src = repo / "hw/ip_templates/pwrmgr/rtl/pwrmgr_fsm.sv.tpl"
impl_dst = rtl_dir / "pwrmgr_fsm_impl.sv"

if template_src.exists():
    impl_text = Template(template_src.read_text()).render(wait_for_external_reset=True)
elif plain_src.exists():
    impl_text = plain_src.read_text()
else:
    raise FileNotFoundError("Unable to locate pwrmgr_fsm source under hw/ip_templates/pwrmgr/rtl")

impl_dst.write_text(impl_text)

has_ext_reset_ports = "int_reset_req_i" in impl_text and "ext_reset_req_i" in impl_text
has_strap_sampled_port = "strap_sampled_o" in impl_text

extra_reset_ports = ""
if has_ext_reset_ports:
    extra_reset_ports = """\
    .int_reset_req_i(internal_reset_req_i),
    .ext_reset_req_i(ext_reset_req_i),
"""

strap_sampled_port = ""
strap_sampled_tieoff = "  assign strap_sampled_o = 1'b0;\n"
if has_strap_sampled_port:
    strap_sampled_port = "    .strap_sampled_o(strap_sampled_o),\n"
    strap_sampled_tieoff = ""

wrapper_text = f"""\
module pwrmgr_fsm_wrapper import pwrmgr_pkg::*; import pwrmgr_reg_pkg::*;(
  input  logic clk_i,
  input  logic rst_ni,
  input  logic clk_slow_i,
  input  logic rst_slow_ni,
  input  logic req_pwrup_i,
  input  pwrup_cause_e pwrup_cause_i,
  output logic ack_pwrup_o,
  output logic req_pwrdn_o,
  input  logic ack_pwrdn_i,
  input  logic low_power_entry_i,
  input  logic main_pd_ni,
  input  logic [TotalResetWidth-1:0] reset_reqs_i,
  input  logic internal_reset_req_i,
  input  logic ext_reset_req_i,
  input  logic fsm_invalid_i,
  output logic clr_slow_req_o,
  input  logic usb_ip_clk_en_i,
  output logic usb_ip_clk_status_o,
  output logic wkup_o,
  output logic fall_through_o,
  output logic abort_o,
  output logic clr_hint_o,
  output logic clr_cfg_lock_o,
  output pwr_rst_req_t pwr_rst_o,
  input  pwr_rst_rsp_t pwr_rst_i,
  output pwr_clk_req_t ips_clk_en_o,
  input  pwr_clk_rsp_t clk_en_status_i,
  output logic otp_init_o,
  input  logic otp_done_i,
  input  logic otp_idle_i,
  output logic lc_init_o,
  input  logic lc_done_i,
  input  logic lc_idle_i,
  input  lc_ctrl_pkg::lc_tx_t lc_dft_en_i,
  input  lc_ctrl_pkg::lc_tx_t lc_hw_debug_en_i,
  input  logic flash_idle_i,
  input  prim_mubi_pkg::mubi4_t rom_ctrl_done_i,
  input  prim_mubi_pkg::mubi4_t rom_ctrl_good_i,
  output logic strap_o,
  output logic strap_sampled_o,
  output logic low_power_o,
  output lc_ctrl_pkg::lc_tx_t fetch_en_o
);
  pwrmgr_fsm dut (
    .clk_i(clk_i),
    .rst_ni(rst_ni),
    .clk_slow_i(clk_slow_i),
    .rst_slow_ni(rst_slow_ni),
    .req_pwrup_i(req_pwrup_i),
    .pwrup_cause_i(pwrup_cause_i),
    .ack_pwrup_o(ack_pwrup_o),
    .req_pwrdn_o(req_pwrdn_o),
    .ack_pwrdn_i(ack_pwrdn_i),
    .low_power_entry_i(low_power_entry_i),
    .main_pd_ni(main_pd_ni),
    .reset_reqs_i(reset_reqs_i),
    .fsm_invalid_i(fsm_invalid_i),
    .clr_slow_req_o(clr_slow_req_o),
    .usb_ip_clk_en_i(usb_ip_clk_en_i),
    .usb_ip_clk_status_o(usb_ip_clk_status_o),
    .wkup_o(wkup_o),
    .fall_through_o(fall_through_o),
    .abort_o(abort_o),
    .clr_hint_o(clr_hint_o),
    .clr_cfg_lock_o(clr_cfg_lock_o),
{extra_reset_ports}    .pwr_rst_o(pwr_rst_o),
    .pwr_rst_i(pwr_rst_i),
    .ips_clk_en_o(ips_clk_en_o),
    .clk_en_status_i(clk_en_status_i),
    .otp_init_o(otp_init_o),
    .otp_done_i(otp_done_i),
    .otp_idle_i(otp_idle_i),
    .lc_init_o(lc_init_o),
    .lc_done_i(lc_done_i),
    .lc_idle_i(lc_idle_i),
    .lc_dft_en_i(lc_dft_en_i),
    .lc_hw_debug_en_i(lc_hw_debug_en_i),
    .flash_idle_i(flash_idle_i),
    .rom_ctrl_done_i(rom_ctrl_done_i),
    .rom_ctrl_good_i(rom_ctrl_good_i),
    .strap_o(strap_o),
{strap_sampled_port}    .low_power_o(low_power_o),
    .fetch_en_o(fetch_en_o)
  );

{strap_sampled_tieoff}endmodule
"""

tb_text = """\
module tb;
  import pwrmgr_pkg::*;
  import pwrmgr_reg_pkg::*;
  import prim_mubi_pkg::*;

  localparam int HoldCycles = 12;

  logic clk = 0;
  logic clk_slow = 0;
  logic rst_n = 0;
  logic rst_slow_n = 0;
  always #5 clk = ~clk;
  always #13 clk_slow = ~clk_slow;

  logic req_pwrup_i;
  pwrup_cause_e pwrup_cause_i;
  logic ack_pwrup_o;
  logic req_pwrdn_o;
  logic ack_pwrdn_i;
  logic low_power_entry_i;
  logic main_pd_ni;
  logic [TotalResetWidth-1:0] reset_reqs_i;
  logic internal_reset_req_i;
  logic ext_reset_req_i;
  logic fsm_invalid_i;
  logic clr_slow_req_o;
  logic usb_ip_clk_en_i;
  logic usb_ip_clk_status_o;
  logic wkup_o;
  logic fall_through_o;
  logic abort_o;
  logic clr_hint_o;
  logic clr_cfg_lock_o;
  pwr_rst_req_t pwr_rst_o;
  pwr_rst_rsp_t pwr_rst_i;
  pwr_clk_req_t ips_clk_en_o;
  pwr_clk_rsp_t clk_en_status_i;
  logic otp_init_o;
  logic otp_done_i;
  logic otp_idle_i;
  logic lc_init_o;
  logic lc_done_i;
  logic lc_idle_i;
  lc_ctrl_pkg::lc_tx_t lc_dft_en_i;
  lc_ctrl_pkg::lc_tx_t lc_hw_debug_en_i;
  logic flash_idle_i;
  prim_mubi_pkg::mubi4_t rom_ctrl_done_i;
  prim_mubi_pkg::mubi4_t rom_ctrl_good_i;
  logic strap_o;
  logic strap_sampled_o;
  logic low_power_o;
  lc_ctrl_pkg::lc_tx_t fetch_en_o;

  assign pwr_rst_i.rst_lc_src_n = ~pwr_rst_o.rst_lc_req;
  assign pwr_rst_i.rst_sys_src_n = ~pwr_rst_o.rst_sys_req;
  assign clk_en_status_i.main_status = ips_clk_en_o.main_ip_clk_en;
  assign clk_en_status_i.io_status = ips_clk_en_o.io_ip_clk_en;
  assign clk_en_status_i.usb_status = ips_clk_en_o.usb_ip_clk_en;

  pwrmgr_fsm_wrapper dut (
    .clk_i(clk),
    .rst_ni(rst_n),
    .clk_slow_i(clk_slow),
    .rst_slow_ni(rst_slow_n),
    .req_pwrup_i(req_pwrup_i),
    .pwrup_cause_i(pwrup_cause_i),
    .ack_pwrup_o(ack_pwrup_o),
    .req_pwrdn_o(req_pwrdn_o),
    .ack_pwrdn_i(ack_pwrdn_i),
    .low_power_entry_i(low_power_entry_i),
    .main_pd_ni(main_pd_ni),
    .reset_reqs_i(reset_reqs_i),
    .internal_reset_req_i(internal_reset_req_i),
    .ext_reset_req_i(ext_reset_req_i),
    .fsm_invalid_i(fsm_invalid_i),
    .clr_slow_req_o(clr_slow_req_o),
    .usb_ip_clk_en_i(usb_ip_clk_en_i),
    .usb_ip_clk_status_o(usb_ip_clk_status_o),
    .wkup_o(wkup_o),
    .fall_through_o(fall_through_o),
    .abort_o(abort_o),
    .clr_hint_o(clr_hint_o),
    .clr_cfg_lock_o(clr_cfg_lock_o),
    .pwr_rst_o(pwr_rst_o),
    .pwr_rst_i(pwr_rst_i),
    .ips_clk_en_o(ips_clk_en_o),
    .clk_en_status_i(clk_en_status_i),
    .otp_init_o(otp_init_o),
    .otp_done_i(otp_done_i),
    .otp_idle_i(otp_idle_i),
    .lc_init_o(lc_init_o),
    .lc_done_i(lc_done_i),
    .lc_idle_i(lc_idle_i),
    .lc_dft_en_i(lc_dft_en_i),
    .lc_hw_debug_en_i(lc_hw_debug_en_i),
    .flash_idle_i(flash_idle_i),
    .rom_ctrl_done_i(rom_ctrl_done_i),
    .rom_ctrl_good_i(rom_ctrl_good_i),
    .strap_o(strap_o),
    .strap_sampled_o(strap_sampled_o),
    .low_power_o(low_power_o),
    .fetch_en_o(fetch_en_o)
  );

  task automatic wait_for_active();
    wait (fetch_en_o == lc_ctrl_pkg::On);
    repeat (2) @(posedge clk);
  endtask

  task automatic boot_to_active(input pwrup_cause_e cause);
    pwrup_cause_i = cause;
    req_pwrup_i = 1'b1;
    @(posedge ack_pwrup_o);
    @(posedge clk);
    req_pwrup_i = 1'b0;
    wait_for_active();
  endtask

  task automatic wait_for_reset_hold();
    wait ((fetch_en_o == lc_ctrl_pkg::Off) && (pwr_rst_o.rst_sys_req != '0));
    repeat (2) @(posedge clk);
  endtask

  task automatic require_reset_still_held(input string phase);
    repeat (HoldCycles) @(posedge clk);
    if (fetch_en_o == lc_ctrl_pkg::On) begin
      $fatal(1, "%s resumed CPU fetch early: fetch_en=%0h", phase, fetch_en_o);
    end
    if (pwr_rst_o.rst_sys_req == '0) begin
      $fatal(1, "%s released rst_sys_req early: rst_sys_req=%0h", phase, pwr_rst_o.rst_sys_req);
    end
  endtask

  initial begin
    req_pwrup_i = 1'b0;
    pwrup_cause_i = Por;
    ack_pwrdn_i = 1'b1;
    low_power_entry_i = 1'b0;
    main_pd_ni = 1'b1;
    reset_reqs_i = '0;
    internal_reset_req_i = 1'b0;
    ext_reset_req_i = 1'b0;
    fsm_invalid_i = 1'b0;
    usb_ip_clk_en_i = 1'b1;
    otp_done_i = 1'b1;
    otp_idle_i = 1'b1;
    lc_done_i = 1'b1;
    lc_idle_i = 1'b1;
    lc_dft_en_i = lc_ctrl_pkg::Off;
    lc_hw_debug_en_i = lc_ctrl_pkg::Off;
    flash_idle_i = 1'b1;
    rom_ctrl_done_i = prim_mubi_pkg::MuBi4True;
    rom_ctrl_good_i = prim_mubi_pkg::MuBi4True;

    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    rst_slow_n = 1'b1;

    boot_to_active(Por);

    pwrup_cause_i = Reset;
    reset_reqs_i[ResetSwReqIdx] = 1'b1;
    internal_reset_req_i = 1'b1;
    wait_for_reset_hold();

    reset_reqs_i[ResetSwReqIdx] = 1'b0;
    internal_reset_req_i = 1'b0;
    require_reset_still_held("before external reset assertion");

    reset_reqs_i[NumRstReqs-1] = 1'b1;
    ext_reset_req_i = 1'b1;
    require_reset_still_held("while external reset is asserted");

    reset_reqs_i[NumRstReqs-1] = 1'b0;
    ext_reset_req_i = 1'b0;
    wait_for_active();
    $finish(0);
  end

  initial begin
    #5000ns;
    $fatal(1, "timeout waiting for reset flow completion");
  end
endmodule
"""

core_text = """\
CAPI=2:
name: lowrisc:dv:tbgen_pwrmgr_fsm_test:0.1
description: Minimal pwrmgr_fsm external reset wait reproducer
filesets:
  files_rtl:
    depend:
      - lowrisc:ip:lc_ctrl_pkg:0.1
      - lowrisc:prim:all:0.1
      - lowrisc:prim:lc_sender:0.1
      - lowrisc:prim:sparse_fsm:0
    files:
      - rtl/pwrmgr_reg_pkg.sv
      - rtl/pwrmgr_pkg.sv
      - rtl/pwrmgr_fsm_impl.sv
      - tb/pwrmgr_fsm_wrapper.sv
      - tb/tb.sv
    file_type: systemVerilogSource

parameters:
  SYNTHESIS:
    datatype: bool
    paramtype: vlogdefine

targets:
  sim:
    default_tool: vcs
    filesets:
      - files_rtl
    toplevel: tb
    parameters:
      - SYNTHESIS=true
    tools:
      vcs:
        vcs_options:
          - "-timescale=1ns/1ps"
"""

(tb_dir / "tbgen_pwrmgr_fsm_test.core").write_text(core_text)
(tb_subdir / "pwrmgr_fsm_wrapper.sv").write_text(wrapper_text)
(tb_subdir / "tb.sv").write_text(tb_text)
PY

set +e
fusesoc --cores-root . --cores-root "$TB_DIR" run \
  --target=sim --tool=vcs --build-root "$BUILD_ROOT" "$CORE_NAME"
rc=$?
set -e

LOG_FILE="$BUILD_ROOT/sim-vcs/vcs.log"
if [ -f "$LOG_FILE" ] && grep -Eq 'Fatal:|ASSERT FAILED|UVM_FATAL|Error:' "$LOG_FILE"; then
  rc=1
fi

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: pwrmgr_external_reset_wait ... PASS"
else
  echo "TEST: pwrmgr_external_reset_wait ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"
exit "$rc"
