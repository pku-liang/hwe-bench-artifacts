#!/bin/bash
set -euo pipefail

cd /home/opentitan

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Ensure toolchain and Verible are available even if the caller does not source BASH_ENV.
  source /etc/opentitan_tools_path.sh
fi

TB_DIR=/home/opentitan/.tb_wrendi
TEST_NAME=spi_device_wrendi_csr
SIM_CFG="$TB_DIR/${TEST_NAME}_sim_cfg.hjson"
VSEQ_FILE="$TB_DIR/${TEST_NAME}_vseq.sv"
VSEQ_LIST=hw/ip/spi_device/dv/env/seq_lib/spi_device_vseq_list.sv
SCRATCH_ROOT="$TB_DIR/out"
RUN_LOG="$TB_DIR/${TEST_NAME}.log"

mkdir -p "$TB_DIR"
rm -rf "$SCRATCH_ROOT"

cat > "$VSEQ_FILE" <<'EOF'
class spi_device_wrendi_csr_vseq extends spi_device_base_vseq;
  `uvm_object_utils(spi_device_wrendi_csr_vseq)
  `uvm_object_new

  virtual task check_rw_csr(string csr_name, bit [31:0] value);
    uvm_reg csr;

    csr = ral.get_reg_by_name(csr_name);
    `DV_CHECK_NE_FATAL(csr, null, $sformatf("Missing CSR %0s", csr_name))

    csr_wr(.ptr(csr), .value(value));
    csr_rd_check(.ptr(csr), .compare_value(value));
  endtask

  virtual task body();
    check_rw_csr("cmd_info_wren", 32'h8000_0006);
    check_rw_csr("cmd_info_wrdi", 32'h8000_0004);
  endtask
endclass
EOF

python - <<'PY'
from pathlib import Path

vseq_list = Path("hw/ip/spi_device/dv/env/seq_lib/spi_device_vseq_list.sv")
text = vseq_list.read_text(encoding="utf-8")
anchor = '`include "spi_device_pass_data_translation_vseq.sv"\n'
extra = '`include "/home/opentitan/.tb_wrendi/spi_device_wrendi_csr_vseq.sv"\n'
if extra not in text:
    if anchor not in text:
        raise SystemExit(f"Anchor include not found in {vseq_list}")
    text = text.replace(anchor, anchor + extra)
    vseq_list.write_text(text, encoding="utf-8")

Path("/home/opentitan/.tb_wrendi/spi_device_wrendi_csr_sim_cfg.hjson").write_text(
    """{
  name: spi_device
  import_cfgs: ["{proj_root}/hw/ip/spi_device/dv/spi_device_sim_cfg.hjson"]
  tests: [
    {
      name: spi_device_wrendi_csr
      uvm_test_seq: spi_device_wrendi_csr_vseq
      reseed: 1
    }
  ]
}
""",
    encoding="utf-8",
)
PY

set +e
timeout 1800 ./util/dvsim/dvsim.py "$SIM_CFG" \
  -i "$TEST_NAME" \
  -t vcs \
  --fixed-seed=1 \
  --build-seed=1 \
  --scratch-root "$SCRATCH_ROOT" \
  > "$RUN_LOG" 2>&1
rc=$?
set -e

cat "$RUN_LOG"

echo "HWE_BENCH_RESULTS_START"
if [[ "$rc" -eq 0 ]]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
