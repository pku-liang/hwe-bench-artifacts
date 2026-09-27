#!/bin/bash
cd /home/opentitan || exit 1
set -uo pipefail

TEST_NAME="spid_readcmd_sfdp_shift"
WORKDIR="/home/opentitan/.tb_spid_readcmd_sfdp"
SCRATCH_ROOT="${WORKDIR}/scratch"
DV_LOG="${WORKDIR}/dvsim.stdout.log"

mkdir -p "${WORKDIR}"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

python - <<'PY'
from pathlib import Path


def replace_once(text: str, old: str, new: str, label: str) -> str:
    if old not in text:
        raise SystemExit(f"missing expected block: {label}")
    return text.replace(old, new, 1)


common = Path("hw/ip/spi_device/pre_dv/tb/spid_common.sv")
common_text = common.read_text(encoding="utf-8")
payload_arg_old = "    input spi_data_t   payload [$]\n"
payload_arg_new = "    ref spi_data_t     payload [$]\n"
if payload_arg_old not in common_text:
    raise SystemExit("missing expected block: payload args")
common_text = common_text.replace(payload_arg_old, payload_arg_new)
common.write_text(common_text, encoding="utf-8")

tb = Path("hw/ip/spi_device/pre_dv/tb/spid_readcmd_tb.sv")
tb_text = tb.read_text(encoding="utf-8")
tb_text = replace_once(
    tb_text,
    "  localparam time SckPeriod = 14000; // 14ns\n",
    "  localparam time SckPeriod = 14000; // 14ns\n"
    "  localparam logic [23:0] SfdpReadAddr = 24'h00_0080;\n"
    "  localparam int unsigned SfdpReadSize = 8;\n",
    "localparams",
)
tb_text = replace_once(
    tb_text,
    """      begin
        #20us
        $display("TEST TIMED OUT!!");
      end
""",
    """      begin
        #20us
        $display("TEST TIMED OUT!!");
        dv_test_status_pkg::dv_test_status(1'b 0);
        $fatal(1, "timeout");
      end
""",
    "timeout branch",
)
tb_text = replace_once(
    tb_text,
    """  static task host();
    automatic spi_data_t sfdp_data [$];
    bit test_passed;
    test_passed = 1'b 1;

    wait(init_done.triggered);
    // SW initializatio completed. Issues sequences

    // Issue SFDP: 4 byte read @ 0x80
    $display("Sending a SFDP command");
    spiflash_readsfdp(tb_sif, 8'h 5A, 24'h 00_0080, 4, sfdp_data);

    // Complete the simulation
    if (test_passed) begin
      $display("TEST PASSED CHECKS");
    end else begin
      // Add error log
    end
  endtask : host
""",
    """  static task host();
    automatic spi_data_t sfdp_data [$];
    bit test_passed;
    test_passed = 1'b 1;

    wait(init_done.triggered);

    $display("Sending a SFDP command");
    spiflash_readsfdp(tb_sif, 8'h 5A, SfdpReadAddr, SfdpReadSize, sfdp_data);

    for (int i = 0 ; i < SfdpReadSize ; i++) begin
      automatic spi_data_t exp_byte;
      exp_byte = spi_data_t'(SfdpReadAddr + 24'(i));
      if (sfdp_data[i] !== exp_byte) begin
        $display("SFDP mismatch idx=%0d exp=%02x got=%02x", i, exp_byte, sfdp_data[i]);
        test_passed = 1'b 0;
      end
    end

    dv_test_status_pkg::dv_test_status(test_passed);
    if (!test_passed) begin
      $fatal(1, "SFDP data mismatch");
    end
  endtask : host
""",
    "host task",
)
tb_text = replace_once(
    tb_text,
    """  static task sw();
    automatic logic sw_gnt; // sram grant signal. always 1 in this test
    // Driving default

    // Initialize the DPSRAM
    sw_gnt = 1'b 1;
    for (int i = 0 ; i < SramDepth ; i++) begin
      sram_writeword(sw_clk, sw_l2m, sw_gnt, sw_m2l, SramAw'(i), $urandom());
    end

    // Configure

    #100ns ->init_done;

    forever begin
      @(posedge clk);
    end
  endtask : sw
""",
    """  static task sw();
    automatic logic sw_gnt;
    automatic logic [SramDw-1:0] word_data;
    automatic int unsigned byte_idx;

    sw_gnt = 1'b 1;
    for (int i = 0 ; i < SramDepth ; i++) begin
      sram_writeword(sw_clk, sw_l2m, sw_gnt, sw_m2l, SramAw'(i), '0);
    end

    for (int i = 0 ; i < SramSfdpDepth ; i++) begin
      byte_idx = i * 4;
      word_data = {
        spi_data_t'(byte_idx + 3),
        spi_data_t'(byte_idx + 2),
        spi_data_t'(byte_idx + 1),
        spi_data_t'(byte_idx + 0)
      };
      sram_writeword(sw_clk, sw_l2m, sw_gnt, sw_m2l, SramSfdpIdx + sram_addr_t'(i), word_data);
    end

    #100ns ->init_done;

    forever begin
      @(posedge clk);
    end
  endtask : sw
""",
    "sw task",
)
tb.write_text(tb_text, encoding="utf-8")
PY
patch_rc=$?
if [[ ${patch_rc} -ne 0 ]]; then
  emit_result FAIL
  exit 1
fi

rm -rf "${SCRATCH_ROOT}"

set +e
timeout 1800s python util/dvsim/dvsim.py \
  hw/ip/spi_device/pre_dv/spid_readcmd_sim_cfg.hjson \
  -i spid_readcmd_smoke \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --purge | tee "${DV_LOG}"
rc=${PIPESTATUS[0]}
set -e

mapfile -t run_logs < <(find "${SCRATCH_ROOT}" -path '*/out/run.log' -type f | sort)

if [[ ${rc} -eq 0 ]] && [[ ${#run_logs[@]} -gt 0 ]]; then
  emit_result PASS
  exit 0
fi

emit_result FAIL
exit 1
