#!/bin/bash
cd /home/opentitan
set -uo pipefail

TEST_NAME="pinmux_tap_strap0_reset_pull_en"
TB_DIR="/home/opentitan/.tb_pinmux_reset"
BUILD_DIR="${TB_DIR}/build"
RUN_LOG="${TB_DIR}/fusesoc_run.log"

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/pinmux_reset_tb.sv" <<'EOF'
module pinmux_reset_tb;
  import pinmux_pkg::*;
  import pinmux_reg_pkg::*;
  import prim_pad_wrapper_pkg::*;

  localparam int Tap0PadIdx = 30;
  localparam target_cfg_t TestTargetCfg = '{
    tck_idx:        0,
    tms_idx:        0,
    trst_idx:       0,
    tdi_idx:        0,
    tdo_idx:        0,
    tap_strap0_idx: Tap0PadIdx,
    tap_strap1_idx: 0,
    dft_strap0_idx: 0,
    dft_strap1_idx: 0,
    usb_dp_idx:     0,
    usb_dn_idx:     0,
    usb_sense_idx:  0,
    dio_pad_type:   {NDioPads{BidirStd}},
    mio_pad_type:   {NMioPads{BidirStd}},
    dio_scan_role:  {NDioPads{NoScan}},
    mio_scan_role:  {NMioPads{NoScan}}
  };

  logic clk_i = 1'b0;
  logic clk_aon_i = 1'b0;
  logic rst_ni = 1'b0;
  logic rst_sys_ni = 1'b0;
  logic rst_aon_ni = 1'b0;

  prim_mubi_pkg::mubi4_t scanmode_i;
  logic sleep_en_i;
  logic strap_en_i;
  logic strap_en_override_i;
  lc_ctrl_pkg::lc_tx_t lc_dft_en_i;
  lc_ctrl_pkg::lc_tx_t lc_hw_debug_en_i;
  lc_ctrl_pkg::lc_tx_t lc_check_byp_en_i;
  lc_ctrl_pkg::lc_tx_t lc_escalate_en_i;
  logic dft_hold_tap_sel_i;
  logic usbdev_dppullup_en_i;
  logic usbdev_dnpullup_en_i;
  logic usbdev_suspend_req_i;
  logic usbdev_wake_ack_i;
  tlul_pkg::tl_h2d_t tl_i;
  prim_alert_pkg::alert_rx_t [NumAlerts-1:0] alert_rx_i;
  logic [NMioPeriphOut-1:0] periph_to_mio_i;
  logic [NMioPeriphOut-1:0] periph_to_mio_oe_i;
  logic [NDioPads-1:0] periph_to_dio_i;
  logic [NDioPads-1:0] periph_to_dio_oe_i;
  logic [NMioPads-1:0] mio_in_i;
  logic [NDioPads-1:0] dio_in_i;
  jtag_pkg::jtag_rsp_t lc_jtag_i;
  jtag_pkg::jtag_rsp_t rv_jtag_i;
  jtag_pkg::jtag_rsp_t dft_jtag_i;

  logic pin_wkup_req_o;
  logic usb_wkup_req_o;
  lc_ctrl_pkg::lc_tx_t pinmux_hw_debug_en_o;
  dft_strap_test_req_t dft_strap_test_o;
  jtag_pkg::jtag_req_t lc_jtag_o;
  jtag_pkg::jtag_req_t rv_jtag_o;
  jtag_pkg::jtag_req_t dft_jtag_o;
  logic usb_dppullup_en_o;
  logic usb_dnpullup_en_o;
  logic usbdev_bus_not_idle_o;
  logic usbdev_bus_reset_o;
  logic usbdev_sense_lost_o;
  logic usbdev_wake_detect_active_o;
  tlul_pkg::tl_d2h_t tl_o;
  prim_alert_pkg::alert_tx_t [NumAlerts-1:0] alert_tx_o;
  logic [NMioPeriphIn-1:0] mio_to_periph_o;
  logic [NDioPads-1:0] dio_to_periph_o;
  prim_pad_wrapper_pkg::pad_attr_t [NMioPads-1:0] mio_attr_o;
  logic [NMioPads-1:0] mio_out_o;
  logic [NMioPads-1:0] mio_oe_o;
  prim_pad_wrapper_pkg::pad_attr_t [NDioPads-1:0] dio_attr_o;
  logic [NDioPads-1:0] dio_out_o;
  logic [NDioPads-1:0] dio_oe_o;

  always #5 clk_i = ~clk_i;
  always #7 clk_aon_i = ~clk_aon_i;

  initial begin
    scanmode_i = prim_mubi_pkg::MuBi4False;
    sleep_en_i = 1'b0;
    strap_en_i = 1'b0;
    strap_en_override_i = 1'b0;
    lc_dft_en_i = lc_ctrl_pkg::Off;
    lc_hw_debug_en_i = lc_ctrl_pkg::Off;
    lc_check_byp_en_i = lc_ctrl_pkg::Off;
    lc_escalate_en_i = lc_ctrl_pkg::Off;
    dft_hold_tap_sel_i = 1'b0;
    usbdev_dppullup_en_i = 1'b0;
    usbdev_dnpullup_en_i = 1'b0;
    usbdev_suspend_req_i = 1'b0;
    usbdev_wake_ack_i = 1'b0;
    tl_i = tlul_pkg::TL_H2D_DEFAULT;
    alert_rx_i = '{default: '0};
    periph_to_mio_i = '0;
    periph_to_mio_oe_i = '0;
    periph_to_dio_i = '0;
    periph_to_dio_oe_i = '0;
    mio_in_i = '0;
    dio_in_i = '0;
    lc_jtag_i = '0;
    rv_jtag_i = '0;
    dft_jtag_i = '0;
  end

  pinmux #(
    .TargetCfg(TestTargetCfg),
    .SecVolatileRawUnlockEn(1'b0)
  ) dut (
    .clk_i,
    .rst_ni,
    .rst_sys_ni,
    .scanmode_i,
    .clk_aon_i,
    .rst_aon_ni,
    .pin_wkup_req_o,
    .usb_wkup_req_o,
    .sleep_en_i,
    .strap_en_i,
    .strap_en_override_i,
    .lc_dft_en_i,
    .lc_hw_debug_en_i,
    .lc_check_byp_en_i,
    .lc_escalate_en_i,
    .pinmux_hw_debug_en_o,
    .dft_strap_test_o,
    .dft_hold_tap_sel_i,
    .lc_jtag_o,
    .lc_jtag_i,
    .rv_jtag_o,
    .rv_jtag_i,
    .dft_jtag_o,
    .dft_jtag_i,
    .usbdev_dppullup_en_i,
    .usbdev_dnpullup_en_i,
    .usb_dppullup_en_o,
    .usb_dnpullup_en_o,
    .usbdev_suspend_req_i,
    .usbdev_wake_ack_i,
    .usbdev_bus_not_idle_o,
    .usbdev_bus_reset_o,
    .usbdev_sense_lost_o,
    .usbdev_wake_detect_active_o,
    .tl_i,
    .tl_o,
    .alert_rx_i,
    .alert_tx_o,
    .periph_to_mio_i,
    .periph_to_mio_oe_i,
    .mio_to_periph_o,
    .periph_to_dio_i,
    .periph_to_dio_oe_i,
    .dio_to_periph_o,
    .mio_attr_o,
    .mio_out_o,
    .mio_oe_o,
    .mio_in_i,
    .dio_attr_o,
    .dio_out_o,
    .dio_oe_o,
    .dio_in_i
  );

  initial begin
    repeat (2) @(posedge clk_i);
    if (dut.mio_pad_attr_q[Tap0PadIdx].pull_en !== 1'b1) begin
      $fatal(1, "TB_RESULT: FAIL tap_strap0 pull_en during reset is %0b, expected 1", dut.mio_pad_attr_q[Tap0PadIdx].pull_en);
    end

    rst_ni = 1'b1;
    rst_sys_ni = 1'b1;
    rst_aon_ni = 1'b1;

    repeat (2) @(posedge clk_i);
    if (dut.mio_pad_attr_q[Tap0PadIdx].pull_en !== 1'b1) begin
      $fatal(1, "TB_RESULT: FAIL tap_strap0 pull_en after reset release is %0b, expected 1", dut.mio_pad_attr_q[Tap0PadIdx].pull_en);
    end

    $display("TB_RESULT: PASS pinmux_reset_tb observed pull_en=1 for tap strap 0");
    $finish;
  end
endmodule
EOF

cat > "${TB_DIR}/pinmux_reset_tb.core" <<'EOF'
CAPI=2:
name: "local:tb:pinmux_reset_tb:0.1"
description: "Minimal pinmux reset reproducer for TAP strap 0 pull-down"
filesets:
  files_tb:
    depend:
      - lowrisc:ip:pinmux
    files:
      - pinmux_reset_tb.sv
    file_type: systemVerilogSource

targets:
  sim:
    default_tool: vcs
    filesets:
      - files_tb
    toplevel: pinmux_reset_tb
    tools:
      vcs:
        vcs_options:
          - "-timescale=1ns/1ps"
EOF

timeout 1700 \
  fusesoc --cores-root=/home/opentitan --cores-root="${TB_DIR}" run --no-export \
  --build-root "${BUILD_DIR}" --flag=fileset_ip --target=sim --tool=vcs \
  local:tb:pinmux_reset_tb:0.1 \
  2>&1 | tee "${RUN_LOG}"
cmd_rc=${PIPESTATUS[0]}

if [ "${cmd_rc}" -eq 124 ]; then
  rc=124
elif [ "${cmd_rc}" -ne 0 ]; then
  rc="${cmd_rc}"
elif grep -Fq "TB_RESULT: PASS" "${RUN_LOG}"; then
  rc=0
else
  rc=1
fi

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
