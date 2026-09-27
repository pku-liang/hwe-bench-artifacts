#!/bin/bash
set -euo pipefail

cd /home/caliptra-rtl
export CALIPTRA_ROOT=/home/caliptra-rtl

scratch_dir="/home/caliptra-rtl/scratch/pr134_tb"
vf_src="/home/caliptra-rtl/src/integration/config/caliptra_top_tb.vf"
vf_dst="${scratch_dir}/caliptra_top_tb.vf"
tb_dst="${scratch_dir}/pr134_qspi_split_harness.sv"
test_name="qspi_split_interface_compile"

mkdir -p "${scratch_dir}"

emit_result() {
  local status="$1"
  local message="$2"

  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${test_name} ... ${status}"
  if [[ -n "${message}" ]]; then
    echo "INFO: ${message}"
  fi
  echo "HWE_BENCH_RESULTS_END"
}

if ! python3 - "${vf_src}" "${vf_dst}" <<'PY'
from pathlib import Path
import sys

vf_src = Path(sys.argv[1])
vf_dst = Path(sys.argv[2])

lines = []
replaced = False
for line in vf_src.read_text().splitlines():
    if line == "${CALIPTRA_ROOT}/src/integration/tb/caliptra_top_tb.sv":
        lines.append("${CALIPTRA_ROOT}/scratch/pr134_tb/pr134_qspi_split_harness.sv")
        replaced = True
    else:
        lines.append(line)

if not replaced:
    raise SystemExit("expected caliptra_top_tb.sv entry not found in caliptra_top_tb.vf")

vf_dst.write_text("\n".join(lines) + "\n")
PY
then
  emit_result "FAIL" "could not build scratch Verilator file list"
  exit 1
fi

write_harness() {
  local oe_port="$1"

  python3 - "${oe_port}" "${tb_dst}" <<'PY'
from pathlib import Path
import sys

oe_port = sys.argv[1]
tb_dst = Path(sys.argv[2])

tb_dst.write_text(f"""`default_nettype none
`include "common_defines.sv"
`include "config_defines.svh"
`include "caliptra_macros.svh"

module pr134_qspi_split_harness;
  import soc_ifc_pkg::*;

  logic core_clk;
  logic rst_l;
  logic cptra_pwrgood;
  logic cptra_rst_b;
  logic [255:0] cptra_obf_key;

  logic jtag_tck;
  logic jtag_tms;
  logic jtag_tdi;
  logic jtag_trst_n;
  logic jtag_tdo;

  logic [`CALIPTRA_APB_ADDR_WIDTH-1:0] PADDR;
  logic [2:0] PPROT;
  logic PSEL;
  logic PENABLE;
  logic PWRITE;
  logic [`CALIPTRA_APB_DATA_WIDTH-1:0] PWDATA;
  logic [`CALIPTRA_APB_USER_WIDTH-1:0] PAUSER;
  logic PREADY;
  logic PSLVERR;
  logic [`CALIPTRA_APB_DATA_WIDTH-1:0] PRDATA;

  logic qspi_clk;
  logic [`CALIPTRA_QSPI_CS_WIDTH-1:0] qspi_cs_n;
  wire  [`CALIPTRA_QSPI_IO_WIDTH-1:0] qspi_bus;
  logic [`CALIPTRA_QSPI_IO_WIDTH-1:0] qspi_d_i;
  logic [`CALIPTRA_QSPI_IO_WIDTH-1:0] qspi_d_o;
  logic [`CALIPTRA_QSPI_IO_WIDTH-1:0] qspi_d_oe;

`ifdef CALIPTRA_INTERNAL_UART
  logic uart_loopback;
`endif

  el2_mem_if el2_mem_export ();

  logic mbox_sram_cs;
  logic mbox_sram_we;
  logic [MBOX_ADDR_W-1:0] mbox_sram_addr;
  logic [MBOX_DATA_AND_ECC_W-1:0] mbox_sram_wdata;
  logic [MBOX_DATA_AND_ECC_W-1:0] mbox_sram_rdata;

  logic imem_cs;
  logic [`CALIPTRA_IMEM_ADDR_WIDTH-1:0] imem_addr;
  logic [`CALIPTRA_IMEM_DATA_WIDTH-1:0] imem_rdata;

  logic ready_for_fuses;
  logic ready_for_fw_push;
  logic ready_for_runtime;
  logic mailbox_data_avail;
  logic mailbox_flow_done;
  logic BootFSM_BrkPoint;
  logic cptra_error_fatal;
  logic cptra_error_non_fatal;
  logic etrng_req;
  logic [3:0] itrng_data;
  logic itrng_valid;
  logic [63:0] generic_input_wires;
  logic [63:0] generic_output_wires;
  security_state_t security_state;
  logic scan_mode;

  assign cptra_pwrgood = rst_l;
  assign cptra_rst_b = rst_l;
  assign cptra_obf_key = '0;
  assign jtag_tck = '0;
  assign jtag_tms = '0;
  assign jtag_tdi = '0;
  assign jtag_trst_n = '0;
  assign PADDR = '0;
  assign PPROT = '0;
  assign PSEL = '0;
  assign PENABLE = '0;
  assign PWRITE = '0;
  assign PWDATA = '0;
  assign PAUSER = '0;
  assign mbox_sram_rdata = '0;
  assign imem_rdata = '0;
  assign BootFSM_BrkPoint = '0;
  assign itrng_data = '0;
  assign itrng_valid = '0;
  assign generic_input_wires = '0;
  assign security_state = security_state_t'('0);
  assign scan_mode = '0;
`ifdef CALIPTRA_INTERNAL_UART
  assign uart_loopback = '0;
`endif

  for (genvar ii = 0; ii < `CALIPTRA_QSPI_IO_WIDTH; ii += 1) begin : gen_qspi_bus
    assign qspi_bus[ii] = qspi_d_oe[ii] ? qspi_d_o[ii] : 1'bz;
  end
  assign qspi_d_i = qspi_bus;

  caliptra_top caliptra_top_dut (
    .cptra_pwrgood(cptra_pwrgood),
    .cptra_rst_b(cptra_rst_b),
    .clk(core_clk),
    .cptra_obf_key(cptra_obf_key),
    .jtag_tck(jtag_tck),
    .jtag_tms(jtag_tms),
    .jtag_tdi(jtag_tdi),
    .jtag_trst_n(jtag_trst_n),
    .jtag_tdo(jtag_tdo),
    .PADDR(PADDR),
    .PPROT(PPROT),
    .PSEL(PSEL),
    .PENABLE(PENABLE),
    .PWRITE(PWRITE),
    .PWDATA(PWDATA),
    .PAUSER(PAUSER),
    .PREADY(PREADY),
    .PSLVERR(PSLVERR),
    .PRDATA(PRDATA),
    .qspi_clk_o(qspi_clk),
    .qspi_cs_no(qspi_cs_n),
    .qspi_d_i(qspi_d_i),
    .qspi_d_o(qspi_d_o),
    .{oe_port}(qspi_d_oe),
`ifdef CALIPTRA_INTERNAL_UART
    .uart_tx(uart_loopback),
    .uart_rx(uart_loopback),
`endif
    .el2_mem_export(el2_mem_export),
    .mbox_sram_cs(mbox_sram_cs),
    .mbox_sram_we(mbox_sram_we),
    .mbox_sram_addr(mbox_sram_addr),
    .mbox_sram_wdata(mbox_sram_wdata),
    .mbox_sram_rdata(mbox_sram_rdata),
    .imem_cs(imem_cs),
    .imem_addr(imem_addr),
    .imem_rdata(imem_rdata),
    .ready_for_fuses(ready_for_fuses),
    .ready_for_fw_push(ready_for_fw_push),
    .ready_for_runtime(ready_for_runtime),
    .mailbox_data_avail(mailbox_data_avail),
    .mailbox_flow_done(mailbox_flow_done),
    .BootFSM_BrkPoint(BootFSM_BrkPoint),
    .cptra_error_fatal(cptra_error_fatal),
    .cptra_error_non_fatal(cptra_error_non_fatal),
    .etrng_req(etrng_req),
    .itrng_data(itrng_data),
    .itrng_valid(itrng_valid),
    .generic_input_wires(generic_input_wires),
    .generic_output_wires(generic_output_wires),
    .security_state(security_state),
    .scan_mode(scan_mode)
  );
endmodule
""")
PY
}

run_lint() {
  local oe_port="$1"
  local log_file="${scratch_dir}/verilator_${oe_port}.log"

  write_harness "${oe_port}"
  verilator --lint-only --timing \
    +define+RV_OPENSOURCE \
    +define+CALIPTRA_INTERNAL_QSPI+CALIPTRA_INTERNAL_TRNG+CALIPTRA_INTERNAL_UART \
    -Wno-WIDTH -Wno-UNOPTFLAT -Wno-LITENDIAN -Wno-CMPCONST -Wno-MULTIDRIVEN -Wno-UNPACKED \
    -f "${vf_dst}" \
    --top-module pr134_qspi_split_harness \
    -f /home/caliptra-rtl/src/integration/config/caliptra_top_tb.vlt \
    2>&1 | tee "${log_file}"
}

if run_lint qspi_d_en_o; then
  emit_result "PASS" "accepted output-enable port qspi_d_en_o"
  exit 0
fi

if run_lint qspi_d_oe; then
  emit_result "PASS" "accepted output-enable port qspi_d_oe"
  exit 0
fi

emit_result "FAIL" "caliptra_top did not elaborate with separated QSPI input, output, and output-enable ports"
exit 1
