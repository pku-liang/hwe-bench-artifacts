#!/bin/bash
cd /home/opentitan || exit 1
set -u
set -o pipefail

TEST_NAME="spi_cmdparse_busy_blocks_write_cmds"
TB_DIR="/home/opentitan/.tb_spi_busy_cmdparse"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/tb.sv" <<'EOF'
module tb;
  import spi_device_pkg::*;

  logic clk_i;
  logic rst_ni;
  logic data_valid_i;
  spi_byte_t data_i;
  spi_mode_e spi_mode_i;
  cmd_info_t [NumTotalCmdInfo-1:0] cmd_info_i;
  logic sck_status_busy_i;

  io_mode_e io_mode_o;
  sel_datapath_e sel_dp_o;
  sel_datapath_e cmd_only_sel_dp_o;
  cmd_info_t cmd_info_o;
  logic [CmdInfoIdxW-1:0] cmd_info_idx_o;
  cmd_info_t cmd_only_info_o;
  logic [CmdInfoIdxW-1:0] cmd_only_info_idx_o;
  logic cmd_sync_pulse_o;
  logic cfg_intercept_en_status_i;
  logic cfg_intercept_en_jedec_i;
  logic cfg_intercept_en_sfdp_i;
  logic cmd_read_pipeline_sel_o;
  logic intercept_status_o;
  logic intercept_jedec_o;
  logic intercept_sfdp_o;
  logic cmd_config_req_o;
  logic [4:0] cmd_config_idx_o;

  spi_cmdparse dut (.*);

  initial clk_i = 1'b0;
  always #5 clk_i = ~clk_i;

  task automatic load_cmd_info;
    int i;
    begin
      for (i = 0; i < NumTotalCmdInfo; i++) begin
        cmd_info_i[i] = CmdInfoInput;
      end

      cmd_info_i[CmdInfoWrEn] = '{
        valid: 1'b1,
        opcode: 8'h06,
        addr_mode: AddrDisabled,
        payload_dir: PayloadIn,
        read_pipeline_mode: RdPipeZeroStages,
        default: '0
      };

      cmd_info_i[CmdInfoReserveStart] = '{
        valid: 1'b1,
        opcode: 8'hA0,
        addr_mode: AddrDisabled,
        payload_dir: PayloadIn,
        read_pipeline_mode: RdPipeZeroStages,
        upload: 1'b1,
        busy: 1'b1,
        default: '0
      };
    end
  endtask

  task automatic reset_dut;
    begin
      data_valid_i = 1'b0;
      data_i = '0;
      sck_status_busy_i = 1'b0;
      rst_ni = 1'b0;
      repeat (2) @(posedge clk_i);
      rst_ni = 1'b1;
      @(negedge clk_i);
    end
  endtask

  task automatic expect_cmd_only_sel(
    input string name,
    input logic busy,
    input spi_byte_t opcode,
    input sel_datapath_e expected_dp
  );
    begin
      reset_dut();
      sck_status_busy_i = busy;
      data_i = opcode;
      data_valid_i = 1'b1;
      #1;

      if (cmd_only_sel_dp_o !== expected_dp) begin
        $fatal(1, "CASE_FAIL %s expected=%0b got=%0b busy=%0b opcode=0x%0h",
               name, expected_dp, cmd_only_sel_dp_o, busy, opcode);
      end else begin
        $display("CASE_PASS %s", name);
      end

      @(posedge clk_i);
      data_valid_i = 1'b0;
      data_i = '0;
    end
  endtask

  initial begin
    cfg_intercept_en_status_i = 1'b0;
    cfg_intercept_en_jedec_i = 1'b0;
    cfg_intercept_en_sfdp_i = 1'b0;
    spi_mode_i = FlashMode;
    load_cmd_info();

    expect_cmd_only_sel("idle_wren_allowed", 1'b0, 8'h06, DpWrEn);
    expect_cmd_only_sel("busy_wren_blocked", 1'b1, 8'h06, DpNone);
    expect_cmd_only_sel("busy_upload_blocked", 1'b1, 8'hA0, DpNone);

    $display("SIM_PASS");
    $finish;
  end

  initial begin
    #1000;
    $fatal(1, "SIM_FAIL timeout");
  end
endmodule
EOF

cat > "$TB_DIR/files.f" <<EOF
+incdir+/home/opentitan/hw/ip/prim/rtl
/home/opentitan/hw/ip/spi_device/rtl/spi_device_reg_pkg.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_device_pkg.sv
/home/opentitan/hw/ip/spi_device/rtl/spi_cmdparse.sv
$TB_DIR/tb.sv
EOF

vcs -full64 -sverilog -timescale=1ns/1ps +define+SYNTHESIS \
  -f "$TB_DIR/files.f" \
  -top tb \
  -o "$TB_DIR/simv" \
  -l "$TB_DIR/compile.log"
compile_rc=$?

if [ $compile_rc -ne 0 ]; then
  tail -n 80 "$TB_DIR/compile.log"
  emit_result "FAIL"
  exit $compile_rc
fi

"$TB_DIR/simv" | tee "$TB_DIR/run.log"
run_rc=${PIPESTATUS[0]}

if [ $run_rc -eq 0 ] && grep -q '^SIM_PASS$' "$TB_DIR/run.log"; then
  emit_result "PASS"
  exit 0
else
  emit_result "FAIL"
  exit 1
fi
