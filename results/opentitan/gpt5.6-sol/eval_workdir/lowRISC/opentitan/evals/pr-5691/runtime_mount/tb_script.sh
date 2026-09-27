#!/bin/bash
cd /home/opentitan
set -uo pipefail
set +e

TB_ROOT=/home/opentitan/.tb_tlul_adapter_sram_intg_pt
SCRATCH=/home/opentitan/.tb_tlul_adapter_sram_intg_pt_dvsim
RUN_LOG="${SCRATCH}.cmd.log"
BUILD_LOG="$SCRATCH/HEAD/tlul_adapter_sram-sim-vcs/default/build.log"
SIMV="$SCRATCH/HEAD/tlul_adapter_sram-sim-vcs/default/simv"
TEST_NAME="tlul_adapter_sram_intg_pt_build"

mkdir -p "$TB_ROOT"

print_logs() {
  if [[ -f "$RUN_LOG" ]]; then
    cat "$RUN_LOG"
  fi
  if [[ -f "$BUILD_LOG" ]]; then
    cat "$BUILD_LOG"
  fi
}

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

cat > "$TB_ROOT/tb.sv" <<'EOF'
module tb;
  import tlul_pkg::*;

  logic clk_i;
  logic rst_ni;
  tl_h2d_t tl_i;
  tl_d2h_t tl_o;
  logic req_o;
  logic gnt_i;
  logic we_o;
  logic [7:0] addr_o;
  logic [38:0] wdata_o;
  logic [38:0] wmask_o;
  logic intg_error_o;
  logic [38:0] rdata_i;
  logic rvalid_i;
  logic [1:0] rerror_i;

  initial clk_i = 1'b0;
  always #5 clk_i = ~clk_i;

  initial begin
    rst_ni = 1'b0;
    tl_i = '0;
    gnt_i = 1'b0;
    rdata_i = '0;
    rvalid_i = 1'b0;
    rerror_i = '0;
    #20;
    rst_ni = 1'b1;
    #20;
    $display("TB_PASS");
    $finish;
  end

  tlul_adapter_sram #(
    .SramAw(8),
    .SramDw(32),
    .Outstanding(1),
    .ByteAccess(0),
    .ErrOnRead(0),
    .EnableDataIntgPt(1)
  ) dut (
    .clk_i(clk_i),
    .rst_ni(rst_ni),
    .tl_i(tl_i),
    .tl_o(tl_o),
    .en_ifetch_i(InstrDis),
    .req_o(req_o),
    .gnt_i(gnt_i),
    .we_o(we_o),
    .addr_o(addr_o),
    .wdata_o(wdata_o),
    .wmask_o(wmask_o),
    .intg_error_o(intg_error_o),
    .rdata_i(rdata_i),
    .rvalid_i(rvalid_i),
    .rerror_i(rerror_i)
  );
endmodule
EOF

cat > "$TB_ROOT/tlul_adapter_sram_intg_pt_tb.core" <<'EOF'
CAPI=2:
name: "lowrisc:dv:tlul_adapter_sram_intg_pt_tb:0.1"
description: "Minimal TLUL adapter SRAM data integrity passthrough TB"
filesets:
  files_dv:
    depend:
      - lowrisc:tlul:adapter_sram:0.1
      - lowrisc:tlul:trans_intg:0.1
      - lowrisc:prim:secded:0.1
    files:
      - tb.sv
    file_type: systemVerilogSource

targets:
  sim:
    default_tool: vcs
    toplevel: tb
    filesets:
      - files_dv
EOF

cat > "$TB_ROOT/tlul_adapter_sram_intg_pt_sim_cfg.hjson" <<'EOF'
{
  name: tlul_adapter_sram_intg_pt_tb
  dut: tlul_adapter_sram
  tb: tb
  tool: vcs
  fusesoc_core: lowrisc:dv:tlul_adapter_sram_intg_pt_tb:0.1
  import_cfgs: ["{proj_root}/hw/dv/tools/dvsim/common_sim_cfg.hjson"]
  reseed: 1
  tests: [
    {
      name: build_check
    }
  ]
  regressions: [
    {
      name: smoke
      tests: ["build_check"]
    }
  ]
}
EOF

rm -rf "$SCRATCH"
python util/dvsim/dvsim.py \
  "$TB_ROOT/tlul_adapter_sram_intg_pt_sim_cfg.hjson" \
  -i build_check \
  -t vcs \
  --build-only \
  --fixed-seed 1 \
  --max-parallel 1 \
  --scratch-root "$SCRATCH" \
  > "$RUN_LOG" 2>&1
rc=$?

if [[ -x "$SIMV" ]]; then
  print_logs
  emit_result "PASS"
  exit 0
fi

print_logs
emit_result "FAIL"
exit "${rc:-1}"
