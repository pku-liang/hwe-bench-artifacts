#!/bin/bash
cd /home/opentitan || exit 1

set +e

TB_ROOT=/home/opentitan/.tb_alert_handler_edn
RUN_LOG="$TB_ROOT/fusesoc_vcs.log"
TEST_NAME="alert_handler_edn_build"

export PATH=/tools/riscv/bin:/tools/verible/bin:$PATH

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: $TEST_NAME ... $status"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "$TB_ROOT"
mkdir -p "$TB_ROOT"

cat > "$TB_ROOT/alert_handler_edn_smoke_tb.sv" <<'EOF'
module alert_handler_edn_smoke_tb;
  import alert_pkg::*;
  import prim_alert_pkg::*;
  import prim_esc_pkg::*;
  import tlul_pkg::*;
  import edn_pkg::*;

  logic clk_i;
  logic rst_ni;
  logic clk_edn_i;
  logic rst_edn_ni;
  tl_h2d_t tl_i;
  tl_d2h_t tl_o;
  logic intr_classa_o;
  logic intr_classb_o;
  logic intr_classc_o;
  logic intr_classd_o;
  alert_crashdump_t crashdump_o;
  edn_req_t edn_o;
  edn_rsp_t edn_i;
  alert_tx_t [NAlerts-1:0] alert_tx_i;
  alert_rx_t [NAlerts-1:0] alert_rx_o;
  esc_rx_t [N_ESC_SEV-1:0] esc_rx_i;
  esc_tx_t [N_ESC_SEV-1:0] esc_tx_o;

  alert_handler dut (
    .clk_i(clk_i),
    .rst_ni(rst_ni),
    .clk_edn_i(clk_edn_i),
    .rst_edn_ni(rst_edn_ni),
    .tl_i(tl_i),
    .tl_o(tl_o),
    .intr_classa_o(intr_classa_o),
    .intr_classb_o(intr_classb_o),
    .intr_classc_o(intr_classc_o),
    .intr_classd_o(intr_classd_o),
    .crashdump_o(crashdump_o),
    .edn_o(edn_o),
    .edn_i(edn_i),
    .alert_tx_i(alert_tx_i),
    .alert_rx_o(alert_rx_o),
    .esc_rx_i(esc_rx_i),
    .esc_tx_o(esc_tx_o)
  );
endmodule
EOF

cat > "$TB_ROOT/alert_handler_edn_smoke.core" <<'EOF'
CAPI=2:
name: "lowrisc:dv:alert_handler_edn_smoke:0.1"
description: "Standalone build-only EDN connectivity check for alert_handler"

filesets:
  files_dut:
    depend:
      - lowrisc:ip:tlul:0.1
      - lowrisc:prim:all:0.1
      - lowrisc:prim:lfsr:0.1
      - lowrisc:prim:edn_req:0.1
      - lowrisc:ip:edn_pkg:0.1
    files:
      - ../hw/ip/alert_handler/rtl/alert_handler_reg_pkg.sv
      - ../hw/ip/alert_handler/rtl/alert_handler_reg_top.sv
      - ../hw/ip/alert_handler/rtl/alert_pkg.sv
      - ../hw/ip/alert_handler/rtl/alert_handler_reg_wrap.sv
      - ../hw/ip/alert_handler/rtl/alert_handler_class.sv
      - ../hw/ip/alert_handler/rtl/alert_handler_ping_timer.sv
      - ../hw/ip/alert_handler/rtl/alert_handler_esc_timer.sv
      - ../hw/ip/alert_handler/rtl/alert_handler_accu.sv
      - ../hw/ip/alert_handler/rtl/alert_handler.sv
    file_type: systemVerilogSource
  files_tb:
    files:
      - alert_handler_edn_smoke_tb.sv
    file_type: systemVerilogSource

targets:
  sim:
    default_tool: vcs
    filesets:
      - files_dut
      - files_tb
    toplevel: alert_handler_edn_smoke_tb
EOF

if command -v fusesoc >/dev/null 2>&1; then
  FUSESOC_CMD=(fusesoc)
else
  FUSESOC_CMD=(python -m fusesoc.main)
fi

timeout 1800 "${FUSESOC_CMD[@]}" \
  --cores-root . \
  --cores-root "$TB_ROOT" \
  run \
  --target=sim \
  --tool=vcs \
  --setup \
  --build \
  lowrisc:dv:alert_handler_edn_smoke:0.1 \
  2>&1 | tee "$RUN_LOG"
cmd_rc=${PIPESTATUS[0]}

if [ "$cmd_rc" -eq 0 ]; then
  emit_result "PASS"
  exit 0
fi

if [ "$cmd_rc" -eq 124 ]; then
  emit_result "FAIL"
  exit 124
fi

emit_result "FAIL"
exit "${cmd_rc:-1}"
