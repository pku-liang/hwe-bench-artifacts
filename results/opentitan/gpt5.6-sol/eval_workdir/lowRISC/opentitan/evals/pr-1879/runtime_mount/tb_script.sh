#!/bin/bash
cd /home/opentitan
set +e

TEST_NAME="tlul_adapter_host_protocol"
TB_DIR="/home/opentitan/.tb_tlul_adapter_host"
COMPILE_LOG="$TB_DIR/compile.log"
RUN_LOG="$TB_DIR/run.log"
FILELIST="$TB_DIR/files.f"
WRAP_SV="$TB_DIR/dut_wrap.sv"
TB_SV="$TB_DIR/tb.sv"
SIMV="$TB_DIR/simv"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

if [[ -f /home/opentitan/hw/ip/tlul/rtl/tlul_adapter_host.sv ]]; then
  DUT_FILE="/home/opentitan/hw/ip/tlul/rtl/tlul_adapter_host.sv"
  cat > "$WRAP_SV" <<'EOF'
module dut_wrap (
  input  logic               clk_i,
  input  logic               rst_ni,
  input  logic               req_i,
  output logic               gnt_o,
  input  logic [31:0]        addr_i,
  input  logic               we_i,
  input  logic [31:0]        wdata_i,
  input  logic [3:0]         be_i,
  output logic               valid_o,
  output logic [31:0]        rdata_o,
  output logic               err_o,
  output tlul_pkg::tl_h2d_t  tl_o,
  input  tlul_pkg::tl_d2h_t  tl_i
);
  tlul_adapter_host #(
    .MAX_REQS(1)
  ) u_dut (
    .clk_i,
    .rst_ni,
    .req_i,
    .gnt_o,
    .addr_i,
    .we_i,
    .wdata_i,
    .be_i,
    .valid_o,
    .rdata_o,
    .err_o,
    .tl_o,
    .tl_i
  );
endmodule
EOF
else
  DUT_FILE="/home/opentitan/hw/ip/rv_dm/rtl/tlul_adapter_host.sv"
  cat > "$WRAP_SV" <<'EOF'
module dut_wrap (
  input  logic               clk_i,
  input  logic               rst_ni,
  input  logic               req_i,
  output logic               gnt_o,
  input  logic [31:0]        addr_i,
  input  logic               we_i,
  input  logic [31:0]        wdata_i,
  input  logic [3:0]         be_i,
  output logic               valid_o,
  output logic [31:0]        rdata_o,
  output logic               err_o,
  output tlul_pkg::tl_h2d_t  tl_o,
  input  tlul_pkg::tl_d2h_t  tl_i
);
  tlul_adapter_host #(
    .AW(32),
    .DW(32)
  ) u_dut (
    .clk_i,
    .rst_ni,
    .req_i,
    .gnt_o,
    .addr_i,
    .we_i,
    .wdata_i,
    .be_i,
    .size_i(2'b10),
    .valid_o,
    .rdata_o,
    .tl_o,
    .tl_i
  );

  assign err_o = 1'b0;
endmodule
EOF
fi

cat > "$TB_SV" <<'EOF'
module tb;
  logic clk_i;
  logic rst_ni;
  logic req_i;
  logic gnt_o;
  logic [31:0] addr_i;
  logic we_i;
  logic [31:0] wdata_i;
  logic [3:0] be_i;
  logic valid_o;
  logic [31:0] rdata_o;
  logic err_o;
  tlul_pkg::tl_h2d_t tl_o;
  tlul_pkg::tl_d2h_t tl_i;

  dut_wrap u_dut (
    .clk_i,
    .rst_ni,
    .req_i,
    .gnt_o,
    .addr_i,
    .we_i,
    .wdata_i,
    .be_i,
    .valid_o,
    .rdata_o,
    .err_o,
    .tl_o,
    .tl_i
  );

  initial clk_i = 1'b0;
  always #5 clk_i = ~clk_i;

  task automatic drive_read_without_be;
    begin
      tl_i.a_ready = 1'b1;
      req_i = 1'b1;
      we_i = 1'b0;
      be_i = 4'b0000;
      addr_i = 32'h1000_0000;
      wdata_i = 32'h0000_0000;
      @(posedge clk_i);
      #1;
      if (tl_o.a_opcode !== tlul_pkg::Get) begin
        $fatal(1, "expected Get opcode, got %0d", tl_o.a_opcode);
      end
      if (tl_o.a_mask !== 4'hf) begin
        $fatal(1, "read mask mismatch: expected 0xf got 0x%0h", tl_o.a_mask);
      end
      req_i = 1'b0;
      @(posedge clk_i);
    end
  endtask

  task automatic drive_partial_write;
    begin
      tl_i.a_ready = 1'b1;
      req_i = 1'b1;
      we_i = 1'b1;
      be_i = 4'b0011;
      addr_i = 32'h1000_0000;
      wdata_i = 32'h1122_3344;
      @(posedge clk_i);
      #1;
      if (tl_o.a_opcode !== tlul_pkg::PutPartialData) begin
        $fatal(1, "partial write opcode mismatch: expected PutPartialData got %0d",
               tl_o.a_opcode);
      end
      if (tl_o.a_mask !== 4'b0011) begin
        $fatal(1, "partial write mask mismatch: expected 0x3 got 0x%0h", tl_o.a_mask);
      end
      req_i = 1'b0;
      @(posedge clk_i);
    end
  endtask

  initial begin
    tl_i = '0;
    req_i = 1'b0;
    we_i = 1'b0;
    be_i = 4'b0000;
    addr_i = 32'h0000_0000;
    wdata_i = 32'h0000_0000;
    rst_ni = 1'b0;

    repeat (2) @(posedge clk_i);
    rst_ni = 1'b1;
    @(posedge clk_i);

    drive_read_without_be();
    drive_partial_write();

    $display("TB_PASS");
    $finish;
  end
endmodule
EOF

cat > "$FILELIST" <<EOF
+incdir+/home/opentitan/hw/ip/prim/rtl
/home/opentitan/hw/top_earlgrey/rtl/top_pkg.sv
/home/opentitan/hw/ip/tlul/rtl/tlul_pkg.sv
$DUT_FILE
$WRAP_SV
$TB_SV
EOF

vcs -full64 -sverilog -f "$FILELIST" -top tb -Mdir="$TB_DIR/csrc" -o "$SIMV" -l "$COMPILE_LOG"
compile_rc=$?

if [[ $compile_rc -ne 0 ]]; then
  echo "[ERROR] VCS compile failed for $TEST_NAME"
  tail -n 80 "$COMPILE_LOG"
  emit_result FAIL
  exit 1
fi

"$SIMV" -l "$RUN_LOG"
run_rc=$?

if [[ $run_rc -eq 0 ]] && grep -q "TB_PASS" "$RUN_LOG"; then
  emit_result PASS
  exit 0
fi

echo "[ERROR] Simulation failed or did not reach TB_PASS for $TEST_NAME"
tail -n 80 "$RUN_LOG"
emit_result FAIL
exit 1
