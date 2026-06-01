#!/bin/bash
set -euo pipefail

cd /home/caliptra-rtl

workdir=/home/caliptra-rtl/.hwe_axi_sub_arb
rm -rf "$workdir"
mkdir -p "$workdir"

cat > "$workdir/axi_sub_arb_issue_tb.sv" <<'SVEOF'
`timescale 1ns/1ps

module axi_sub_arb_issue_tb;
  import axi_pkg::*;

  localparam int AW = 32;
  localparam int DW = 32;
  localparam int UW = 8;
  localparam int IW = 2;
  localparam logic [AW-1:0] READ_ADDR  = 32'h0000_0040;
  localparam logic [AW-1:0] WRITE_ADDR = 32'h0000_0020;

  logic clk;
  logic rst_n;

  logic          r_dv;
  logic [AW-1:0] r_addr;
  logic [UW-1:0] r_user;
  logic [IW-1:0] r_id;
  logic [2:0]    r_size;
  logic          r_last;
  logic          r_hld;
  logic          r_err;
  logic [DW-1:0] r_rdata;

  logic          w_dv;
  logic [AW-1:0] w_addr;
  logic [UW-1:0] w_user;
  logic [IW-1:0] w_id;
  logic [DW-1:0] w_wdata;
  logic [DW/8-1:0] w_wstrb;
  logic [2:0]    w_size;
  logic          w_last;
  logic          w_hld;
  logic          w_err;

  logic          dv;
  logic [AW-1:0] addr;
  logic          write;
  logic [UW-1:0] user;
  logic [IW-1:0] id;
  logic [DW-1:0] wdata;
  logic [DW/8-1:0] wstrb;
  logic [2:0]    size;
  logic          last;
  logic          hld;
  logic          rd_err;
  logic          wr_err;
  logic [DW-1:0] rdata;

  bit failed;

  axi_sub_arb #(
    .AW(AW),
    .DW(DW),
    .UW(UW),
    .IW(IW),
    .C_LAT(0)
  ) dut (
    .clk(clk),
    .rst_n(rst_n),
    .r_dv(r_dv),
    .r_addr(r_addr),
    .r_user(r_user),
    .r_id(r_id),
    .r_size(r_size),
    .r_last(r_last),
    .r_hld(r_hld),
    .r_err(r_err),
    .r_rdata(r_rdata),
    .w_dv(w_dv),
    .w_addr(w_addr),
    .w_user(w_user),
    .w_id(w_id),
    .w_wdata(w_wdata),
    .w_wstrb(w_wstrb),
    .w_size(w_size),
    .w_last(w_last),
    .w_hld(w_hld),
    .w_err(w_err),
    .dv(dv),
    .addr(addr),
    .write(write),
    .user(user),
    .id(id),
    .wdata(wdata),
    .wstrb(wstrb),
    .size(size),
    .last(last),
    .hld(hld),
    .rd_err(rd_err),
    .wr_err(wr_err),
    .rdata(rdata)
  );

  always #5 clk = ~clk;

  task automatic fail_case;
    begin
      failed = 1'b1;
    end
  endtask

  task automatic drive_cycle(
    input logic        i_r_dv,
    input logic [2:0]  i_r_size,
    input logic        i_r_last,
    input logic        i_w_dv,
    input logic [2:0]  i_w_size,
    input logic        i_w_last,
    input logic        i_hld
  );
    begin
      r_dv = i_r_dv;
      r_size = i_r_size;
      r_last = i_r_last;
      w_dv = i_w_dv;
      w_size = i_w_size;
      w_last = i_w_last;
      hld = i_hld;
      #1;
    end
  endtask

  initial begin
    clk = 1'b0;
    rst_n = 1'b0;
    failed = 1'b0;

    r_dv = 1'b0;
    r_addr = READ_ADDR;
    r_user = UW'(8'h11);
    r_id = IW'(2'h1);
    r_size = 3'd2;
    r_last = 1'b0;

    w_dv = 1'b0;
    w_addr = WRITE_ADDR;
    w_user = UW'(8'h22);
    w_id = IW'(2'h2);
    w_wdata = 32'hDEAD_BEEF;
    w_wstrb = '1;
    w_size = 3'd2;
    w_last = 1'b0;

    hld = 1'b0;
    rd_err = 1'b0;
    wr_err = 1'b0;
    rdata = 32'hC0DE_0040;

    repeat (2) @(posedge clk);
    rst_n = 1'b1;

    // Cycle 0: a single-beat read has already won arbitration, but the downstream
    // component is holding the transfer off. The arbiter comment explicitly says the
    // current winner must keep priority when granted during a hold.
    @(negedge clk);
    drive_cycle(1'b1, 3'd2, 1'b1, 1'b0, 3'd0, 1'b0, 1'b1);
    if (!(dv && !write && addr == READ_ADDR && r_hld && w_hld)) begin
      $display("TB_ERROR: stalled read setup cycle did not select the read beat");
      fail_case();
    end
    @(posedge clk);

    // Cycle 1: the same read beat is still stalled and pending.
    @(negedge clk);
    drive_cycle(1'b1, 3'd2, 1'b1, 1'b0, 3'd0, 1'b0, 1'b1);
    if (!(dv && !write && addr == READ_ADDR && r_hld && w_hld)) begin
      $display("TB_ERROR: repeated stalled read cycle did not preserve the read beat");
      fail_case();
    end
    @(posedge clk);

    // Cycle 2: the hold is released exactly when a single-beat write also becomes ready.
    // Correct behavior is to finish the already-granted read first, then let the write go.
    @(negedge clk);
    drive_cycle(1'b1, 3'd2, 1'b1, 1'b1, 3'd2, 1'b1, 1'b0);
    if (!(dv && !write && addr == READ_ADDR && !r_hld && w_hld)) begin
      $display(
        "TB_ERROR: arbiter switched away from the stalled read when the write arrived; write=%0d addr=0x%08x r_hld=%0d w_hld=%0d",
        write,
        addr,
        r_hld,
        w_hld
      );
      fail_case();
    end
    @(posedge clk);

    // Cycle 3: once the read completes, the pending write should be selected.
    @(negedge clk);
    drive_cycle(1'b0, 3'd0, 1'b0, 1'b1, 3'd2, 1'b1, 1'b0);
    if (!(dv && write && addr == WRITE_ADDR && r_hld && !w_hld && wdata == 32'hDEAD_BEEF)) begin
      $display(
        "TB_ERROR: write beat was not serviced after the stalled read completed; write=%0d addr=0x%08x r_hld=%0d w_hld=%0d data=0x%08x",
        write,
        addr,
        r_hld,
        w_hld,
        wdata
      );
      fail_case();
    end
    @(posedge clk);

    if (failed) begin
      $fatal(1, "axi_sub_arb violated winner persistence across a downstream hold");
    end

    $display("TB_INFO: stalled-read arbitration behavior is correct");
    $finish;
  end
endmodule
SVEOF

compile_cmd=(
  verilator
  --binary
  --sv
  --timing
  --top-module axi_sub_arb_issue_tb
  --Mdir "$workdir/obj_dir"
  -Wno-fatal
  -Wno-DECLFILENAME
  -Wno-TIMESCALEMOD
  -Wno-LATCH
  -Wno-UNOPTFLAT
  -Wno-WIDTH
  -Wno-UNSIGNED
  -Wno-UNUSEDSIGNAL
  -Wno-UNUSEDPARAM
  -Wno-IMPORTSTAR
  -I/home/caliptra-rtl/src/libs/rtl
  -I/home/caliptra-rtl/src/caliptra_prim/rtl
  /home/caliptra-rtl/src/axi/rtl/axi_pkg.sv
  /home/caliptra-rtl/src/axi/rtl/axi_sub_arb.sv
  "$workdir/axi_sub_arb_issue_tb.sv"
)

echo "HWE_BENCH_RESULTS_START"
if ! "${compile_cmd[@]}"; then
  echo "TEST: stalled_read_winner_persistence ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit 1
fi

if "$workdir/obj_dir/Vaxi_sub_arb_issue_tb"; then
  echo "TEST: stalled_read_winner_persistence ... PASS"
  echo "HWE_BENCH_RESULTS_END"
  exit 0
else
  status=$?
  echo "TEST: stalled_read_winner_persistence ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
  exit "$status"
fi
