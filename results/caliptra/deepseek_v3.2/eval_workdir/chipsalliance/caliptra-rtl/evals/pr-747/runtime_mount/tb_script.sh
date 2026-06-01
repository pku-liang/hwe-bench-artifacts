#!/bin/bash
set -uo pipefail

cd /home/caliptra-rtl

workdir="/home/caliptra-rtl/.hwe_pr747_ahb_slv_sif"
tb_file="${workdir}/ahb_slv_sif_error_tb.sv"
obj_dir="${workdir}/obj_dir"
compile_log="${workdir}/compile.log"
run_log="${workdir}/run.log"
test_name="ahb_slv_sif_clears_dv_after_error"

rm -rf "${workdir}"
mkdir -p "${workdir}"

cat > "${tb_file}" <<'SV'
module ahb_slv_sif_error_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import ahb_defines_pkg::*;

  localparam int AHB_DATA_WIDTH = 32;
  localparam int CLIENT_DATA_WIDTH = 32;
  localparam int AHB_ADDR_WIDTH = 32;
  localparam int CLIENT_ADDR_WIDTH = 32;

  logic hclk = 0;
  logic hreset_n = 0;
  logic [AHB_ADDR_WIDTH-1:0] haddr_i = '0;
  logic [AHB_DATA_WIDTH-1:0] hwdata_i = '0;
  logic hsel_i = 0;
  logic hwrite_i = 0;
  logic hready_i = 0;
  logic [1:0] htrans_i = 2'b00;
  logic [2:0] hsize_i = 3'b010;

  logic hresp_o;
  logic hreadyout_o;
  logic [AHB_DATA_WIDTH-1:0] hrdata_o;

  logic dv;
  logic hld = 0;
  logic err = 0;
  logic write;
  logic [CLIENT_DATA_WIDTH-1:0] wdata;
  logic [CLIENT_ADDR_WIDTH-1:0] addr;
  logic [CLIENT_DATA_WIDTH-1:0] rdata = '0;

  ahb_slv_sif #(
    .AHB_DATA_WIDTH(AHB_DATA_WIDTH),
    .CLIENT_DATA_WIDTH(CLIENT_DATA_WIDTH),
    .AHB_ADDR_WIDTH(AHB_ADDR_WIDTH),
    .CLIENT_ADDR_WIDTH(CLIENT_ADDR_WIDTH)
  ) dut (
    .hclk,
    .hreset_n,
    .haddr_i,
    .hwdata_i,
    .hsel_i,
    .hwrite_i,
    .hready_i,
    .htrans_i,
    .hsize_i,
    .hresp_o,
    .hreadyout_o,
    .hrdata_o,
    .dv,
    .hld,
    .err,
    .write,
    .wdata,
    .addr,
    .rdata
  );

  always #1 hclk = ~hclk;

  task automatic step(
    input logic next_hready_i,
    input logic next_hsel_i,
    input logic [1:0] next_htrans_i,
    input logic next_hwrite_i,
    input logic [AHB_ADDR_WIDTH-1:0] next_haddr_i,
    input logic [AHB_DATA_WIDTH-1:0] next_hwdata_i,
    input logic next_hld,
    input logic next_err
  );
    begin
      @(negedge hclk);
      hready_i = next_hready_i;
      hsel_i = next_hsel_i;
      htrans_i = next_htrans_i;
      hwrite_i = next_hwrite_i;
      haddr_i = next_haddr_i;
      hwdata_i = next_hwdata_i;
      hld = next_hld;
      err = next_err;
      @(posedge hclk);
      @(negedge hclk);
    end
  endtask

  task automatic check_or_die(
    input bit cond,
    input string msg
  );
    begin
      if (!cond) begin
        $display("TB_ERROR: %s", msg);
        $fatal(1);
      end
    end
  endtask

  task automatic show_state(input string tag);
    begin
      $display(
        "TB_STATE %s hready_i=%0b hsel_i=%0b htrans_i=%0h hld=%0b err=%0b dv=%0b hreadyout_o=%0b hresp_o=%0b err_f=%0b",
        tag, hready_i, hsel_i, htrans_i, hld, err, dv, hreadyout_o, hresp_o, dut.err_f
      );
    end
  endtask

  initial begin
    repeat (2) @(negedge hclk);
    hreset_n = 1'b1;

    step(1'b1, 1'b1, 2'b10, 1'b1, 32'h0000_0040, 32'hCAFE_BABE, 1'b0, 1'b0);
    show_state("request");
    check_or_die(dv == 1'b1, "request was not presented to the component");
    check_or_die(write == 1'b1, "write qualifier was not latched");
    check_or_die(addr == 32'h0000_0040, "address was not latched");
    check_or_die(hreadyout_o == 1'b1, "ready should stay high when the component accepts the request");

    step(1'b0, 1'b0, 2'b00, 1'b0, '0, '0, 1'b1, 1'b0);
    show_state("hold");
    check_or_die(dv == 1'b1, "dv should remain asserted while the component holds the request");
    check_or_die(hreadyout_o == 1'b0, "hold should back-pressure the AHB bus");
    check_or_die(hresp_o == H_OKAY, "hold cycle should still report OKAY");

    step(1'b0, 1'b0, 2'b00, 1'b0, '0, '0, 1'b0, 1'b1);
    show_state("error");
    check_or_die(hresp_o == H_ERROR, "error response should be visible on the AHB side");
    check_or_die(dv == 1'b0, "dv should clear as soon as the component reports an error");

    step(1'b0, 1'b0, 2'b00, 1'b0, '0, '0, 1'b0, 1'b0);
    show_state("recovery");
    check_or_die(hreadyout_o == 1'b1, "second error cycle should release the bus");
    check_or_die(dv == 1'b0, "dv must stay low after the error response has completed");

    $display("TB_PASS");
    $finish;
  end
endmodule
SV

compile_rc=0
run_rc=0
result="FAIL"

verilator --binary --assert --timing -sv \
  -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL -Wno-WIDTH \
  --top-module ahb_slv_sif_error_tb \
  --Mdir "${obj_dir}" \
  src/libs/rtl/ahb_defines_pkg.sv \
  src/libs/rtl/ahb_slv_sif.sv \
  "${tb_file}" \
  > "${compile_log}" 2>&1 || compile_rc=$?

if [[ "${compile_rc}" -eq 0 ]]; then
  "${obj_dir}/Vahb_slv_sif_error_tb" > "${run_log}" 2>&1 || run_rc=$?
else
  run_rc=1
fi

echo "HWE_BENCH_RESULTS_START"
if [[ "${compile_rc}" -eq 0 && "${run_rc}" -eq 0 ]]; then
  result="PASS"
else
  result="FAIL"
fi
echo "TEST: ${test_name} ... ${result}"
echo "HWE_BENCH_RESULTS_END"

if [[ "${compile_rc}" -ne 0 ]]; then
  tail -n 60 "${compile_log}" >&2 || true
  exit "${compile_rc}"
fi

if [[ "${run_rc}" -ne 0 ]]; then
  tail -n 60 "${run_log}" >&2 || true
  exit "${run_rc}"
fi

exit 0
