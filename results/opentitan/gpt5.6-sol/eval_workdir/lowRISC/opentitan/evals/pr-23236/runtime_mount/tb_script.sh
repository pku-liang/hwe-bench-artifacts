#!/bin/bash
set -euo pipefail

cd /home/opentitan || exit 1

SCRATCH_ROOT=/home/opentitan/.tb_hmac_invalid_cfg_priority
mkdir -p "$SCRATCH_ROOT"
rm -rf "$SCRATCH_ROOT"/*

CUSTOM_SEQ_SV="$SCRATCH_ROOT/hmac_invalid_cfg_priority_vseq.sv"
CUSTOM_SEQ_F="$SCRATCH_ROOT/custom_seq.f"
CUSTOM_CFG="$SCRATCH_ROOT/hmac_sim_cfg_invalid_cfg_priority.hjson"

cat > "$CUSTOM_SEQ_SV" <<'EOF'
`include "uvm_macros.svh"

import uvm_pkg::*;
import hmac_env_pkg::*;
import csr_utils_pkg::*;
import prim_sha2_pkg::*;

class hmac_invalid_cfg_priority_vseq extends hmac_base_vseq;
  `uvm_object_utils(hmac_invalid_cfg_priority_vseq)
  `uvm_object_new

  virtual task body();
    bit [31:0] err_code;

    `uvm_info(`gfn, "Starting invalid-config priority check", UVM_LOW)

    hmac_init(.sha_en(1'b0),
              .hmac_en(1'b1),
              .endian_swap(1'b1),
              .digest_swap(1'b1),
              .digest_size(SHA2_None),
              .key_length(Key_256),
              .intr_fifo_empty_en(1'b0),
              .intr_hmac_done_en(1'b0),
              .intr_hmac_err_en(1'b1));

    csr_wr(.ptr(ral.cmd), .value(1'b1 << HashStart));

    csr_spinwait(.ptr(ral.intr_state.hmac_err), .exp_data(1'b1));
    check_interrupts(.interrupts(1 << HmacErr), .check_set(1'b1));

    csr_rd(.ptr(ral.err_code), .value(err_code));
    if (err_code != hmac_env_pkg::SwInvalidConfig) begin
      `uvm_fatal(`gfn, $sformatf("expected SwInvalidConfig, got 0x%0h", err_code))
    end
  endtask
endclass
EOF

printf '%s\n' "$CUSTOM_SEQ_SV" > "$CUSTOM_SEQ_F"

python - <<'PY' "$CUSTOM_CFG"
from pathlib import Path
import sys

src = Path("/home/opentitan/hw/ip/hmac/dv/hmac_sim_cfg.hjson").read_text()
needle = "  // List of regressions.\n"
insert = """    {\n      name: hmac_invalid_cfg_priority\n      uvm_test_seq: hmac_invalid_cfg_priority_vseq\n    }\n\n"""
if needle not in src:
    raise SystemExit("failed to locate regression section in hmac_sim_cfg.hjson")
head, tail = src.split(needle, 1)
marker = "  ]\n\n"
if marker not in head:
    raise SystemExit("failed to locate tests list terminator in hmac_sim_cfg.hjson")
head, rest = head.rsplit(marker, 1)
patched = head + insert + marker + needle + tail
patched = patched.replace(
    "  run_opts: [\"+cdc_instrumentation_enabled=1\"]\n",
    "  run_opts: [\"+cdc_instrumentation_enabled=1\"]\n\n"
    f"  post_flist_opts: \"-f {sys.argv[1].replace('.hjson', '.f')}\"\n",
    1,
)
Path(sys.argv[1]).write_text(patched)
PY

printf '%s\n' "$CUSTOM_SEQ_SV" > "${CUSTOM_CFG%.hjson}.f"

set +e
timeout 1800s ./util/dvsim/dvsim.py \
  "$CUSTOM_CFG" \
  -i hmac_invalid_cfg_priority \
  -t vcs \
  --reseed 1 \
  --fixed-seed 1 \
  --build-seed 1 \
  -mp 1 \
  -sr "$SCRATCH_ROOT" \
  2>&1 | tee "$SCRATCH_ROOT/dvsim.log"
rc=${PIPESTATUS[0]}
set -e

echo "HWE_BENCH_RESULTS_START"
if [[ $rc -eq 0 ]]; then
  echo "TEST: hmac_error_fixed_seed_1 ... PASS"
else
  echo "TEST: hmac_error_fixed_seed_1 ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
