#!/bin/bash
set -euo pipefail

cd /home/opentitan

TB_NAME="otp_ctrl_dai_zeroize_release"
TB_DIR="/home/opentitan/.tb_otp_ctrl_zeroize"
LOG_DIR="${TB_DIR}/logs"
RUN_LOG="${LOG_DIR}/run.log"

mkdir -p "${TB_DIR}" "${LOG_DIR}"
rm -rf "${TB_DIR}/build"

cat > "${TB_DIR}/otp_ctrl_dai_zeroize_tb.sv" <<'SVEOF'
module otp_ctrl_dai_zeroize_tb;
  import prim_mubi_pkg::*;
  import lc_ctrl_pkg::*;
  import otp_ctrl_pkg::*;
  import otp_ctrl_reg_pkg::*;
  import otp_ctrl_part_pkg::*;
  import otp_ctrl_top_specific_pkg::*;

  localparam int unsigned ExpectedCount = ZeroizationValidBound - 1;
  localparam logic [ScrmblBlockWidth-1:0] LowCountWord =
      {{ExpectedCount{1'b1}}, {(ScrmblBlockWidth-ExpectedCount){1'b0}}};
  localparam logic [OtpByteAddrWidth-1:0] Secret0ZeroizeAddr =
      OtpByteAddrWidth'(PartInfo[Secret0Idx].offset + PartInfo[Secret0Idx].size -
                        (ScrmblBlockWidth / 8));

  logic clk_i;
  logic rst_ni;
  logic init_req_i;
  logic init_done_o;
  logic part_init_req_o;
  logic [NumPart-1:0] part_init_done_i;
  lc_tx_t escalate_en_i;
  otp_err_e error_o;
  logic fsm_err_o;
  part_access_t [NumPart-1:0] part_access_i;
  logic [OtpByteAddrWidth-1:0] dai_addr_i;
  dai_cmd_e dai_cmd_i;
  logic dai_req_i;
  logic [NumDaiWords-1:0][31:0] dai_wdata_i;
  logic dai_idle_o;
  logic dai_prog_idle_o;
  logic dai_cmd_done_o;
  logic [NumDaiWords-1:0][31:0] dai_rdata_o;
  logic otp_req_o;
  otp_ctrl_macro_pkg::cmd_e otp_cmd_o;
  logic [otp_ctrl_macro_pkg::OtpSizeWidth-1:0] otp_size_o;
  logic [otp_ctrl_macro_pkg::OtpIfWidth-1:0] otp_wdata_o;
  logic [otp_ctrl_macro_pkg::OtpAddrWidth-1:0] otp_addr_o;
  logic otp_gnt_i;
  logic otp_rvalid_i;
  logic [ScrmblBlockWidth-1:0] otp_rdata_i;
  otp_ctrl_macro_pkg::err_e otp_err_i;
  logic scrmbl_mtx_req_o;
  logic scrmbl_mtx_gnt_i;
  otp_scrmbl_cmd_e scrmbl_cmd_o;
  digest_mode_e scrmbl_mode_o;
  logic [ConstSelWidth-1:0] scrmbl_sel_o;
  logic [ScrmblBlockWidth-1:0] scrmbl_data_o;
  logic scrmbl_valid_o;
  logic scrmbl_ready_i;
  logic scrmbl_valid_i;
  logic [ScrmblBlockWidth-1:0] scrmbl_data_i;
  mubi8_t [NumPart-1:0] zer_trigs_o;
  mubi8_t [NumPart-1:0] zer_i;

  otp_ctrl_dai u_dut (
    .clk_i,
    .rst_ni,
    .init_req_i,
    .init_done_o,
    .part_init_req_o,
    .part_init_done_i,
    .escalate_en_i,
    .error_o,
    .fsm_err_o,
    .part_access_i,
    .dai_addr_i,
    .dai_cmd_i,
    .dai_req_i,
    .dai_wdata_i,
    .dai_idle_o,
    .dai_prog_idle_o,
    .dai_cmd_done_o,
    .dai_rdata_o,
    .otp_req_o,
    .otp_cmd_o,
    .otp_size_o,
    .otp_wdata_o,
    .otp_addr_o,
    .otp_gnt_i,
    .otp_rvalid_i,
    .otp_rdata_i,
    .otp_err_i,
    .scrmbl_mtx_req_o,
    .scrmbl_mtx_gnt_i,
    .scrmbl_cmd_o,
    .scrmbl_mode_o,
    .scrmbl_sel_o,
    .scrmbl_data_o,
    .scrmbl_valid_o,
    .scrmbl_ready_i,
    .scrmbl_valid_i,
    .scrmbl_data_i,
    .zer_trigs_o,
    .zer_i
  );

  always #5 clk_i = ~clk_i;

  task automatic pulse_init_rsp();
    begin
      init_req_i = 1'b1;
      @(posedge clk_i);
      init_req_i = 1'b0;
      otp_rvalid_i = 1'b1;
      otp_err_i = otp_ctrl_macro_pkg::NoError;
      @(posedge clk_i);
      otp_rvalid_i = 1'b0;
    end
  endtask

  task automatic issue_zeroize_rsp();
    begin
      dai_addr_i = Secret0ZeroizeAddr;
      dai_cmd_i = DaiZeroize;
      dai_req_i = 1'b1;
      @(posedge clk_i);
      dai_req_i = 1'b0;
      wait (otp_cmd_o == otp_ctrl_macro_pkg::Zeroize && otp_req_o);
      @(posedge clk_i);
      otp_rdata_i = LowCountWord;
      otp_rvalid_i = 1'b1;
      otp_err_i = otp_ctrl_macro_pkg::NoError;
      @(posedge clk_i);
      otp_rvalid_i = 1'b0;
      otp_rdata_i = '0;
    end
  endtask

  initial begin
    clk_i = 1'b0;
    rst_ni = 1'b0;
    init_req_i = 1'b0;
    part_init_done_i = '1;
    escalate_en_i = Off;
    part_access_i = '0;
    foreach (part_access_i[i]) begin
      part_access_i[i].read_lock = MuBi8False;
      part_access_i[i].write_lock = MuBi8False;
    end
    dai_addr_i = '0;
    dai_cmd_i = DaiRead;
    dai_req_i = 1'b0;
    dai_wdata_i = '0;
    otp_gnt_i = 1'b1;
    otp_rvalid_i = 1'b0;
    otp_rdata_i = '0;
    otp_err_i = otp_ctrl_macro_pkg::NoError;
    scrmbl_mtx_gnt_i = 1'b0;
    scrmbl_ready_i = 1'b0;
    scrmbl_valid_i = 1'b0;
    scrmbl_data_i = '0;
    zer_i = '{default: MuBi8False};

    repeat (3) @(posedge clk_i);
    rst_ni = 1'b1;

    pulse_init_rsp();
    wait (init_done_o && dai_idle_o);
    repeat (2) @(posedge clk_i);

    issue_zeroize_rsp();
    wait (dai_cmd_done_o);
    @(posedge clk_i);

    if (error_o != otp_ctrl_top_specific_pkg::NoError) begin
      $fatal(1, "Unexpected OTP error: %0d", error_o);
    end
    if (dai_rdata_o[0] !== ExpectedCount[31:0]) begin
      $fatal(1, "Expected countones result %0d, got %0d", ExpectedCount, dai_rdata_o[0]);
    end
    if (dai_rdata_o[1] !== 32'd0) begin
      $fatal(1, "Upper word should stay zero, got %0d", dai_rdata_o[1]);
    end
    if (zer_trigs_o[Secret0Idx] !== MuBi8True) begin
      $fatal(1, "Zeroize trigger not asserted for Secret0");
    end

    $display("TB_PASS expected=%0d observed=%0d", ExpectedCount, dai_rdata_o[0]);
    $finish;
  end
endmodule
SVEOF

cat > "${TB_DIR}/otp_ctrl_dai_zeroize.core" <<'COREEOF'
CAPI=2:
name: local:tb:otp_ctrl_dai_zeroize:0.1
description: "Minimal DAI zeroize regression for otp_ctrl"

filesets:
  files_dv:
    depend:
      - lowrisc:darjeeling_ip:otp_ctrl:1.0
    files:
      - otp_ctrl_dai_zeroize_tb.sv
    file_type: systemVerilogSource

targets:
  default:
    default_tool: vcs
    filesets:
      - files_dv
    toplevel: otp_ctrl_dai_zeroize_tb
COREEOF

set +e
(
  cd "${TB_DIR}" && \
  fusesoc --cores-root /home/opentitan --cores-root "${TB_DIR}" run --target=default --tool=vcs local:tb:otp_ctrl_dai_zeroize:0.1
) 2>&1 | tee "${RUN_LOG}"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ] && grep -q "TB_PASS expected=" "${RUN_LOG}"; then
  echo "TEST: ${TB_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  echo "TEST: ${TB_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi
