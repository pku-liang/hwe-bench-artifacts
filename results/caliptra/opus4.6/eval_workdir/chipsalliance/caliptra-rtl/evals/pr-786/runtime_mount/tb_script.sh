#!/bin/bash
set -euo pipefail

cd /home/caliptra-rtl

test_name="sha512_gen_hash_zeroize_unlock"
run_dir="/home/caliptra-rtl/pr786_sha512_unit"
build_dir="${run_dir}/build"
vf_file="${run_dir}/sha512_pr786_tb.vf"
tb_file="${run_dir}/sha512_pr786_tb.sv"

rm -rf "${run_dir}"
mkdir -p "${build_dir}"

cat > "${vf_file}" <<'EOF'
+incdir+${CALIPTRA_ROOT}/src/integration/rtl
+incdir+${CALIPTRA_ROOT}/src/libs/rtl
+incdir+${CALIPTRA_ROOT}/src/keyvault/rtl
+incdir+${CALIPTRA_ROOT}/src/pcrvault/rtl
+incdir+${CALIPTRA_ROOT}/src/sha512/rtl
+incdir+/home/caliptra-rtl/pr786_sha512_unit
${CALIPTRA_ROOT}/src/integration/rtl/config_defines.svh
${CALIPTRA_ROOT}/src/integration/rtl/caliptra_reg_defines.svh
${CALIPTRA_ROOT}/src/libs/rtl/caliptra_sva.svh
${CALIPTRA_ROOT}/src/libs/rtl/caliptra_macros.svh
${CALIPTRA_ROOT}/src/libs/rtl/caliptra_sram.sv
${CALIPTRA_ROOT}/src/libs/rtl/ahb_defines_pkg.sv
${CALIPTRA_ROOT}/src/libs/rtl/caliptra_ahb_srom.sv
${CALIPTRA_ROOT}/src/libs/rtl/ahb_slv_sif.sv
${CALIPTRA_ROOT}/src/libs/rtl/caliptra_icg.sv
${CALIPTRA_ROOT}/src/libs/rtl/clk_gate.sv
${CALIPTRA_ROOT}/src/libs/rtl/caliptra_2ff_sync.sv
${CALIPTRA_ROOT}/src/libs/rtl/skidbuffer.v
${CALIPTRA_ROOT}/src/keyvault/rtl/kv_defines_pkg.sv
${CALIPTRA_ROOT}/src/keyvault/rtl/kv_macros.svh
${CALIPTRA_ROOT}/src/pcrvault/rtl/pv_defines_pkg.sv
${CALIPTRA_ROOT}/src/pcrvault/rtl/pv_macros.svh
${CALIPTRA_ROOT}/src/pcrvault/rtl/pv_gen_hash.sv
${CALIPTRA_ROOT}/src/libs/rtl/ahb_to_reg_adapter.sv
${CALIPTRA_ROOT}/src/keyvault/rtl/kv_reg_pkg.sv
${CALIPTRA_ROOT}/src/keyvault/rtl/kv_reg.sv
${CALIPTRA_ROOT}/src/keyvault/rtl/kv.sv
${CALIPTRA_ROOT}/src/keyvault/rtl/kv_fsm.sv
${CALIPTRA_ROOT}/src/keyvault/rtl/kv_read_client.sv
${CALIPTRA_ROOT}/src/keyvault/rtl/kv_write_client.sv
${CALIPTRA_ROOT}/src/pcrvault/rtl/pv_reg_pkg.sv
${CALIPTRA_ROOT}/src/pcrvault/rtl/pv_reg.sv
${CALIPTRA_ROOT}/src/pcrvault/rtl/pv.sv
${CALIPTRA_ROOT}/src/sha512/rtl/sha512_reg_pkg.sv
${CALIPTRA_ROOT}/src/sha512/rtl/sha512_params_pkg.sv
${CALIPTRA_ROOT}/src/sha512/rtl/sha512_ctrl.sv
${CALIPTRA_ROOT}/src/sha512/rtl/sha512.sv
${CALIPTRA_ROOT}/src/sha512/rtl/sha512_core.v
${CALIPTRA_ROOT}/src/sha512/rtl/sha512_h_constants.v
${CALIPTRA_ROOT}/src/sha512/rtl/sha512_k_constants.v
${CALIPTRA_ROOT}/src/sha512/rtl/sha512_w_mem.v
${CALIPTRA_ROOT}/src/sha512/rtl/sha512_reg.sv
/home/caliptra-rtl/pr786_sha512_unit/sha512_pr786_tb.sv
EOF

cat > "${tb_file}" <<'EOF'
`include "caliptra_reg_defines.svh"
`include "caliptra_reg_field_defines.svh"

module sha512_pr786_tb
  import kv_defines_pkg::*;
  import pv_defines_pkg::*;
();
  localparam CLK_HALF_PERIOD = 1;
  localparam CLK_PERIOD = 2 * CLK_HALF_PERIOD;
  localparam AHB_HTRANS_IDLE = 0;
  localparam AHB_HTRANS_NONSEQ = 2;
  localparam AHB_ADDR_WIDTH = 32;
  localparam AHB_DATA_WIDTH = 32;
  localparam INIT_CMD =
      (1 << `SHA512_REG_SHA512_CTRL_INIT_LOW) &
      `SHA512_REG_SHA512_CTRL_INIT_MASK;
  localparam MODE_SHA_512 = 2'h3;
  localparam ZEROIZE_CMD =
      (1 << `SHA512_REG_SHA512_CTRL_ZEROIZE_LOW) &
      `SHA512_REG_SHA512_CTRL_ZEROIZE_MASK;
  localparam GEN_HASH_START_CMD =
      `SHA512_REG_SHA512_GEN_PCR_HASH_CTRL_START_MASK;

  reg [31:0] cycle_ctr;
  reg [31:0] error_ctr;
  reg [31:0] tc_ctr;
  reg clk_tb;
  reg reset_n_tb;
  reg cptra_pwrgood_tb;
  reg [AHB_ADDR_WIDTH-1:0] haddr_i_tb;
  reg [AHB_DATA_WIDTH-1:0] hwdata_i_tb;
  reg hsel_i_tb;
  reg hwrite_i_tb;
  reg hready_i_tb;
  reg [1:0] htrans_i_tb;
  reg [2:0] hsize_i_tb;
  wire hresp_o_tb;
  wire hreadyout_o_tb;
  wire [AHB_DATA_WIDTH-1:0] hrdata_o_tb;
  pv_read_t pv_read_tb;
  pv_write_t pv_write_tb;
  pv_rd_resp_t pv_rd_resp_tb;
  pv_wr_resp_t pv_wr_resp_tb;
  logic [KV_NUM_DWORDS-1:0][31:0] pcr_signing_hash_tb;
  wire error_intr_tb;
  wire notif_intr_tb;
  reg [31:0] read_data;
  reg [511:0] digest_data;

  sha512_ctrl #(
      .AHB_DATA_WIDTH(32),
      .AHB_ADDR_WIDTH(32)
  ) dut (
      .clk(clk_tb),
      .reset_n(reset_n_tb),
      .cptra_pwrgood(cptra_pwrgood_tb),
      .haddr_i(haddr_i_tb),
      .hwdata_i(hwdata_i_tb),
      .hsel_i(hsel_i_tb),
      .hwrite_i(hwrite_i_tb),
      .hready_i(hready_i_tb),
      .htrans_i(htrans_i_tb),
      .hsize_i(hsize_i_tb),
      .hresp_o(hresp_o_tb),
      .hreadyout_o(hreadyout_o_tb),
      .hrdata_o(hrdata_o_tb),
      .pcr_signing_hash(pcr_signing_hash_tb),
      .pv_read(pv_read_tb),
      .pv_rd_resp(pv_rd_resp_tb),
      .pv_write(pv_write_tb),
      .pv_wr_resp(pv_wr_resp_tb),
      .error_intr(error_intr_tb),
      .notif_intr(notif_intr_tb),
      .debugUnlock_or_scan_mode_switch('0)
  );

  always begin
    #CLK_HALF_PERIOD clk_tb = !clk_tb;
  end

  always begin
    #CLK_PERIOD;
    cycle_ctr = cycle_ctr + 1;
  end

  task init_sim;
    begin
      cycle_ctr = 0;
      error_ctr = 0;
      tc_ctr = 0;
      clk_tb = 0;
      reset_n_tb = 0;
      cptra_pwrgood_tb = 0;
      haddr_i_tb = 0;
      hwdata_i_tb = 0;
      hsel_i_tb = 0;
      hwrite_i_tb = 0;
      hready_i_tb = 0;
      htrans_i_tb = AHB_HTRANS_IDLE;
      hsize_i_tb = 3'b011;
      pv_wr_resp_tb = '0;
      pv_rd_resp_tb = '0;
      pcr_signing_hash_tb = '0;
    end
  endtask

  task reset_dut;
    begin
      reset_n_tb = 0;
      cptra_pwrgood_tb = 0;
      #(4 * CLK_HALF_PERIOD);
      reset_n_tb = 1;
      cptra_pwrgood_tb = 1;
    end
  endtask

  task read_single_word(input [31:0] address);
    begin
      hsel_i_tb = 1;
      haddr_i_tb = address;
      hwrite_i_tb = 0;
      hready_i_tb = 1;
      htrans_i_tb = AHB_HTRANS_NONSEQ;
      hsize_i_tb = 3'b010;
      #CLK_PERIOD;
      hwdata_i_tb = 0;
      haddr_i_tb = 'Z;
      htrans_i_tb = AHB_HTRANS_IDLE;
      read_data = hrdata_o_tb;
    end
  endtask

  task write_single_word(input [31:0] address, input [31:0] word);
    begin
      hsel_i_tb = 1;
      haddr_i_tb = address;
      hwrite_i_tb = 1;
      hready_i_tb = 1;
      htrans_i_tb = AHB_HTRANS_NONSEQ;
      hsize_i_tb = 3'b010;
      #CLK_PERIOD;
      haddr_i_tb = 'Z;
      hwdata_i_tb = word;
      hwrite_i_tb = 0;
      htrans_i_tb = AHB_HTRANS_IDLE;
    end
  endtask

  task wait_status_nonzero(input [31:0] address);
    begin
      read_data = 0;
      #CLK_PERIOD;
      while (read_data == 0) begin
        read_single_word(address);
      end
    end
  endtask

  task write_block(input [1023:0] block);
    begin
      write_single_word(`SHA512_REG_SHA512_BLOCK_0, block[1023:992]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_1, block[991:960]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_2, block[959:928]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_3, block[927:896]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_4, block[895:864]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_5, block[863:832]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_6, block[831:800]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_7, block[799:768]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_8, block[767:736]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_9, block[735:704]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_10, block[703:672]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_11, block[671:640]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_12, block[639:608]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_13, block[607:576]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_14, block[575:544]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_15, block[543:512]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_16, block[511:480]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_17, block[479:448]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_18, block[447:416]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_19, block[415:384]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_20, block[383:352]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_21, block[351:320]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_22, block[319:288]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_23, block[287:256]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_24, block[255:224]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_25, block[223:192]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_26, block[191:160]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_27, block[159:128]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_28, block[127:96]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_29, block[95:64]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_30, block[63:32]);
      write_single_word(`SHA512_REG_SHA512_BLOCK_31, block[31:0]);
    end
  endtask

  task read_digest;
    begin
      read_single_word(`SHA512_REG_SHA512_DIGEST_0);
      digest_data[511:480] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_1);
      digest_data[479:448] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_2);
      digest_data[447:416] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_3);
      digest_data[415:384] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_4);
      digest_data[383:352] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_5);
      digest_data[351:320] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_6);
      digest_data[319:288] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_7);
      digest_data[287:256] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_8);
      digest_data[255:224] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_9);
      digest_data[223:192] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_10);
      digest_data[191:160] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_11);
      digest_data[159:128] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_12);
      digest_data[127:96] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_13);
      digest_data[95:64] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_14);
      digest_data[63:32] = read_data;
      read_single_word(`SHA512_REG_SHA512_DIGEST_15);
      digest_data[31:0] = read_data;
    end
  endtask

  function [31:0] mode_cmd(input [1:0] mode);
    begin
      mode_cmd =
          (mode << `SHA512_REG_SHA512_CTRL_MODE_LOW) &
          `SHA512_REG_SHA512_CTRL_MODE_MASK;
    end
  endfunction

  task check_digest(
      input [255:0] label,
      input [511:0] actual,
      input [511:0] expected
  );
    begin
      if (actual == expected) begin
        $display("%0s: OK", label);
      end
      else begin
        $display("%0s: ERROR", label);
        $display("expected: 0x%0128x", expected);
        $display("actual:   0x%0128x", actual);
        error_ctr = error_ctr + 1;
      end
    end
  endtask

  task gen_hash_zeroize_unlock_test;
    reg [1023:0] abc_block;
    reg [511:0] abc_expected;
    begin
      $display("*** TC%0d - Gen-hash zeroize unlock test started.", tc_ctr);
      tc_ctr = tc_ctr + 1;

      abc_block = 1024'h6162638000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000018;
      abc_expected = 512'hDDAF35A193617ABACC417349AE20413112E6FA4E89A97EA20A9EEEE64B55D39A2192992A274FC1A836BA3C23A3FEEBBD454D4423643CE80E2A9AC94FA54CA49F;

      write_block(abc_block);
      write_single_word(
          `SHA512_REG_SHA512_CTRL,
          INIT_CMD | mode_cmd(MODE_SHA_512)
      );
      #CLK_PERIOD;
      hsel_i_tb = 0;
      wait_status_nonzero(`SHA512_REG_SHA512_STATUS);
      read_digest();
      check_digest("sanity_sha512", digest_data, abc_expected);

      write_single_word(`SHA512_REG_SHA512_CTRL, ZEROIZE_CMD);
      #CLK_PERIOD;
      hsel_i_tb = 0;
      wait_status_nonzero(`SHA512_REG_SHA512_STATUS);
      #(2 * CLK_PERIOD);

      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_NONCE_0, 32'h01234567);
      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_NONCE_1, 32'h89abcdef);
      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_NONCE_2, 32'h0badc0de);
      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_NONCE_3, 32'h13579bdf);
      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_NONCE_4, 32'h2468ace0);
      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_NONCE_5, 32'h55aa55aa);
      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_NONCE_6, 32'ha5a5a5a5);
      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_NONCE_7, 32'hdeadbeef);
      write_single_word(`SHA512_REG_SHA512_GEN_PCR_HASH_CTRL, GEN_HASH_START_CMD);
      #CLK_PERIOD;
      hsel_i_tb = 0;
      wait_status_nonzero(`SHA512_REG_SHA512_GEN_PCR_HASH_STATUS);

      write_single_word(`SHA512_REG_SHA512_CTRL, ZEROIZE_CMD);
      #CLK_PERIOD;
      hsel_i_tb = 0;
      wait_status_nonzero(`SHA512_REG_SHA512_STATUS);
      #(2 * CLK_PERIOD);

      write_block(abc_block);
      write_single_word(
          `SHA512_REG_SHA512_CTRL,
          INIT_CMD | mode_cmd(MODE_SHA_512)
      );
      #CLK_PERIOD;
      hsel_i_tb = 0;
      wait_status_nonzero(`SHA512_REG_SHA512_STATUS);
      read_digest();
      check_digest("post_gen_hash_sha512", digest_data, abc_expected);

      $display("*** TC%0d - Gen-hash zeroize unlock test done.", tc_ctr - 1);
    end
  endtask

  task display_test_result;
    begin
      if (error_ctr == 0) begin
        $display("*** All %0d test cases completed successfully.", tc_ctr);
        $display("* TESTCASE PASSED");
      end
      else begin
        $display("*** %0d test cases completed.", tc_ctr);
        $display("*** %0d errors detected during testing.", error_ctr);
        $display("* TESTCASE FAILED");
        $fatal(1, "sha512 pr786 unit test failed");
      end
    end
  endtask

  initial begin
    $display("   -- PR786 SHA512 unit test started --");
    init_sim();
    reset_dut();
    gen_hash_zeroize_unlock_test();
    display_test_result();
    $display("   -- PR786 SHA512 unit test done. --");
    $finish;
  end
endmodule
EOF

echo "HWE_BENCH_RESULTS_START"

set +e
timeout 30m bash -lc "
  cd '${build_dir}'
  verilator --binary -j 4 --sv \
    -Wno-fatal \
    -Wno-WIDTHEXPAND \
    -Wno-WIDTHTRUNC \
    -Wno-CMPCONST \
    -Wno-MULTIDRIVEN \
    -f '${vf_file}' \
    --top-module sha512_pr786_tb &&
  ./obj_dir/Vsha512_pr786_tb
"
rc=$?
set -e

if [[ ${rc} -eq 0 ]]; then
  echo "TEST: ${test_name} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
fi

if [[ ${rc} -eq 124 ]]; then
  echo "TEST: ${test_name} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 124
fi

echo "TEST: ${test_name} ... FAIL"
echo "HWE_BENCH_RESULTS_END"
exit "${rc}"
