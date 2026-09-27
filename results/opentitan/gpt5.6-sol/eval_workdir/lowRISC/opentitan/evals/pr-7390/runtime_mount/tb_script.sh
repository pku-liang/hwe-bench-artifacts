#!/bin/bash
cd /home/opentitan
set -euo pipefail

TEST_NAME="flash_ctrl_rma_partition_coverage"
TB_DIR="/home/opentitan/.tb_flash_rma_pkg"
COMPILE_LOG="$TB_DIR/compile.log"
RUN_LOG="$TB_DIR/run.log"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/lc_ctrl_pkg_stub.sv" <<'EOF'
package lc_ctrl_pkg;
  parameter int TxWidth = 4;
  typedef enum logic [TxWidth-1:0] {
    On  = 4'b1010,
    Off = 4'b0101
  } lc_tx_e;
  typedef logic [TxWidth-1:0] lc_tx_t;
  parameter int RmaSeedWidth = 32;
  typedef logic [RmaSeedWidth-1:0] lc_flash_rma_seed_t;
endpackage : lc_ctrl_pkg
EOF

cat > "$TB_DIR/jtag_pkg_stub.sv" <<'EOF'
package jtag_pkg;
  typedef struct packed {
    logic tck;
    logic tms;
    logic trst_n;
    logic tdi;
  } jtag_req_t;

  typedef struct packed {
    logic tdo;
    logic tdo_oe;
  } jtag_rsp_t;
endpackage : jtag_pkg
EOF

cat > "$TB_DIR/tlul_pkg_stub.sv" <<'EOF'
package tlul_pkg;
  typedef struct packed {
    logic a_valid;
    logic [31:0] a_address;
    logic [31:0] a_data;
    logic d_ready;
  } tl_h2d_t;

  typedef struct packed {
    logic d_valid;
    logic [31:0] d_data;
    logic d_error;
    logic a_ready;
  } tl_d2h_t;
endpackage : tlul_pkg
EOF

cat > "$TB_DIR/tb.sv" <<'EOF'
module tb;
  import flash_ctrl_pkg::*;

  bit creator_rma_attr, owner_rma_attr, isolated_rma_attr;
  bit creator_wipe, owner_wipe, isolated_wipe, data0_wipe, data1_wipe;

  function automatic bit is_rma_prog_erase_cfg(info_page_cfg_t cfg);
    return cfg.en && cfg.rd_en && cfg.prog_en && cfg.erase_en &&
           cfg.scramble_en && cfg.ecc_en && cfg.he_en;
  endfunction

  initial begin
    foreach (HwInfoPageAttr[i]) begin
      if (HwInfoPageAttr[i].phase == PhaseRma && is_rma_prog_erase_cfg(HwInfoPageAttr[i].cfg)) begin
        if (HwInfoPageAttr[i].page.sel == SeedInfoSel &&
            HwInfoPageAttr[i].page.addr == {SeedBank, CreatorInfoPage}) creator_rma_attr = 1'b1;
        if (HwInfoPageAttr[i].page.sel == SeedInfoSel &&
            HwInfoPageAttr[i].page.addr == {SeedBank, OwnerInfoPage}) owner_rma_attr = 1'b1;
        if (HwInfoPageAttr[i].page.sel == SeedInfoSel &&
            HwInfoPageAttr[i].page.addr == {SeedBank, IsolatedInfoPage}) isolated_rma_attr = 1'b1;
      end
    end

    foreach (RmaWipeEntries[i]) begin
      if (RmaWipeEntries[i].bank == SeedBank &&
          RmaWipeEntries[i].part == FlashPartInfo &&
          RmaWipeEntries[i].info_sel == SeedInfoSel &&
          RmaWipeEntries[i].start_page == {1'b0, CreatorInfoPage} &&
          RmaWipeEntries[i].num_pages == 1) creator_wipe = 1'b1;
      if (RmaWipeEntries[i].bank == SeedBank &&
          RmaWipeEntries[i].part == FlashPartInfo &&
          RmaWipeEntries[i].info_sel == SeedInfoSel &&
          RmaWipeEntries[i].start_page == {1'b0, OwnerInfoPage} &&
          RmaWipeEntries[i].num_pages == 1) owner_wipe = 1'b1;
      if (RmaWipeEntries[i].bank == SeedBank &&
          RmaWipeEntries[i].part == FlashPartInfo &&
          RmaWipeEntries[i].info_sel == SeedInfoSel &&
          RmaWipeEntries[i].start_page == {1'b0, IsolatedInfoPage} &&
          RmaWipeEntries[i].num_pages == 1) isolated_wipe = 1'b1;
      if (RmaWipeEntries[i].bank == 0 &&
          RmaWipeEntries[i].part == FlashPartData &&
          RmaWipeEntries[i].start_page == 0 &&
          RmaWipeEntries[i].num_pages == ((PageW + 1)'(PagesPerBank))) data0_wipe = 1'b1;
      if (RmaWipeEntries[i].bank == 1 &&
          RmaWipeEntries[i].part == FlashPartData &&
          RmaWipeEntries[i].start_page == 0 &&
          RmaWipeEntries[i].num_pages == ((PageW + 1)'(PagesPerBank))) data1_wipe = 1'b1;
    end

    $display("HwInfoRules=%0d WipeEntries=%0d creator_rma_attr=%0d owner_rma_attr=%0d isolated_rma_attr=%0d creator_wipe=%0d owner_wipe=%0d isolated_wipe=%0d data0_wipe=%0d data1_wipe=%0d",
             HwInfoRules, WipeEntries, creator_rma_attr, owner_rma_attr, isolated_rma_attr,
             creator_wipe, owner_wipe, isolated_wipe, data0_wipe, data1_wipe);

    if (HwInfoRules != 5 || WipeEntries != 5 || !creator_rma_attr || !owner_rma_attr ||
        !isolated_rma_attr || !creator_wipe || !owner_wipe || !isolated_wipe ||
        !data0_wipe || !data1_wipe) begin
      $error("RMA partition coverage is incomplete");
      $fatal(1);
    end

    $display("RMA partition coverage is complete");
    $finish;
  end
endmodule
EOF

cat > "$TB_DIR/files.f" <<EOF
/home/opentitan/hw/top_earlgrey/rtl/top_pkg.sv
/home/opentitan/hw/ip/prim/rtl/prim_util_pkg.sv
$TB_DIR/jtag_pkg_stub.sv
$TB_DIR/tlul_pkg_stub.sv
$TB_DIR/lc_ctrl_pkg_stub.sv
/home/opentitan/hw/ip/entropy_src/rtl/entropy_src_pkg.sv
/home/opentitan/hw/ip/edn/rtl/edn_pkg.sv
/home/opentitan/hw/ip/flash_ctrl/rtl/flash_ctrl_reg_pkg.sv
/home/opentitan/hw/ip/flash_ctrl/rtl/flash_ctrl_pkg.sv
$TB_DIR/tb.sv
EOF

set +e
vcs -full64 -sverilog \
  -Mdir="$TB_DIR/csrc" \
  -o "$TB_DIR/simv" \
  -f "$TB_DIR/files.f" \
  -l "$COMPILE_LOG"
compile_rc=$?
set -e

if [ "$compile_rc" -ne 0 ]; then
  emit_result "FAIL"
  exit "$compile_rc"
fi

set +e
"$TB_DIR/simv" | tee "$RUN_LOG"
sim_rc=${PIPESTATUS[0]}
set -e

if [ "$sim_rc" -eq 0 ] && \
   grep -q "RMA partition coverage is complete" "$RUN_LOG" && \
   ! grep -Eq '^(Error|Fatal):' "$RUN_LOG"; then
  emit_result "PASS"
  exit 0
fi

emit_result "FAIL"
exit 1
