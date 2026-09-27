#!/bin/bash
cd /home/opentitan || exit 1
set -u -o pipefail

source /etc/opentitan_tools_path.sh 2>/dev/null || true

TB_NAME="aes_ctrl_update"
TB_ROOT="/home/opentitan/.tb_${TB_NAME}"
SIM_CFG="hw/ip/aes/dv/aes_sim_cfg.hjson"
VSEQ_FILE="hw/ip/aes/dv/env/seq_lib/${TB_NAME}_vseq.sv"
VSEQ_LIST="hw/ip/aes/dv/env/seq_lib/aes_vseq_list.sv"
ENV_CORE="hw/ip/aes/dv/env/aes_env.core"
MSG_ITEM="hw/ip/aes/dv/env/aes_message_item.sv"
DVSIM_LOG="${TB_ROOT}/dvsim.log"
RUN_LOG="${TB_ROOT}/aes.sim.vcs/HEAD/0.${TB_NAME}/out/run.log"
BUILD_LOG="${TB_ROOT}/aes.sim.vcs/HEAD/default/build.log"

rm -rf "${TB_ROOT}"
mkdir -p "${TB_ROOT}"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TB_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

cat > "${VSEQ_FILE}" <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class aes_ctrl_update_vseq extends aes_base_vseq;
  `uvm_object_utils(aes_ctrl_update_vseq)
  `uvm_object_new

  task body();
    bit [7:0][31:0] key = '{
      32'h00112233, 32'h44556677, 32'h8899aabb, 32'hccddeeff,
      32'h0f1e2d3c, 32'h4b5a6978, 32'h8796a5b4, 32'hc3d2e1f0
    };
    bit [3:0][31:0] iv_first = '{
      32'h00000000, 32'h00000000, 32'h00000000, 32'h00000000
    };
    bit [3:0][31:0] iv_second = '{
      32'h89abcdef, 32'h01234567, 32'hfedcba98, 32'h76543210
    };
    bit [3:0][31:0] data_first = '{
      32'h00112233, 32'h44556677, 32'h8899aabb, 32'hccddeeff
    };
    bit [3:0][31:0] data_second = '{
      32'h10213243, 32'h54657687, 32'h98a9bacb, 32'hdcedfe0f
    };
    bit [3:0][31:0] cipher_text;

    cfg.num_messages = 2;

    csr_spinwait(.ptr(ral.status.idle), .exp_data(1'b1));
    set_operation(AES_ENC);
    set_mode(AES_ECB);
    set_key_len(AES_256);
    write_key(key);
    write_iv(iv_first);
    add_data(data_first);
    read_data(cipher_text);

    csr_spinwait(.ptr(ral.status.idle), .exp_data(1'b1));
    set_operation(AES_ENC);
    set_mode(AES_CTR);
    set_key_len(AES_256);
    write_key(key);
    csr_wr(.csr(ral.iv0), .value(iv_second[0]));
    csr_wr(.csr(ral.iv1), .value(iv_second[1]));
    add_data(data_second);
    csr_wr(.csr(ral.iv2), .value(iv_second[2]));
    csr_wr(.csr(ral.iv3), .value(iv_second[3]));
    read_data(cipher_text);
  endtask : body
endclass
EOF

python - <<'PY'
from pathlib import Path

vseq_list = Path("hw/ip/aes/dv/env/seq_lib/aes_vseq_list.sv")
text = vseq_list.read_text(encoding="utf-8")
include_line = '`include "aes_ctrl_update_vseq.sv"\n'
if include_line not in text:
    text = text.rstrip() + "\n\n" + include_line
    vseq_list.write_text(text, encoding="utf-8")

env_core = Path("hw/ip/aes/dv/env/aes_env.core")
text = env_core.read_text(encoding="utf-8")
core_line = "      - seq_lib/aes_ctrl_update_vseq.sv: {is_include_file: true}\n"
needle = "      - seq_lib/aes_stress_vseq.sv: {is_include_file: true}\n"
if core_line not in text:
    text = text.replace(needle, needle + core_line)
    env_core.write_text(text, encoding="utf-8")

sim_cfg = Path("hw/ip/aes/dv/aes_sim_cfg.hjson")
text = sim_cfg.read_text(encoding="utf-8")
test_block = """    {\n      name: aes_ctrl_update\n      uvm_test: aes_base_test\n      uvm_test_seq: aes_ctrl_update_vseq\n      reseed: 1\n    }\n"""
if "name: aes_ctrl_update" not in text:
    marker = "  ]\n\n  // List of regressions.\n"
    text = text.replace(marker, test_block + "  ]\n\n  // List of regressions.\n")
    sim_cfg.write_text(text, encoding="utf-8")

msg_item = Path("hw/ip/aes/dv/env/aes_message_item.sv")
text = msg_item.read_text(encoding="utf-8")
old = """  function void add_start_msg_item(aes_seq_item item);\n    this.aes_mode      = item.mode;\n    this.aes_operation = item.operation;\n    this.aes_keylen    = item.key_len;\n    this.aes_key       = item.key;\n\n    add_data_item(item);\n  endfunction // add_start_msg_item\n"""
new = """  function void add_start_msg_item(aes_seq_item item);\n    this.aes_mode      = item.mode;\n    this.aes_operation = item.operation;\n    this.aes_keylen    = item.key_len;\n    this.aes_key       = item.key;\n    this.aes_iv        = item.iv;\n\n    add_data_item(item);\n  endfunction // add_start_msg_item\n"""
if "this.aes_iv        = item.iv;" not in text:
    text = text.replace(old, new)
    msg_item.write_text(text, encoding="utf-8")
PY

timeout 1800 ./util/dvsim/dvsim.py \
  "${SIM_CFG}" \
  -i "${TB_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --max-parallel 1 \
  --scratch-root "${TB_ROOT}" \
  > "${DVSIM_LOG}" 2>&1
dvsim_rc=$?

if [[ -f "${RUN_LOG}" ]] && \
   grep -q "TEST PASSED CHECKS" "${RUN_LOG}" && \
   grep -q "UVM_ERROR :    0" "${RUN_LOG}" && \
   grep -q "UVM_FATAL :    0" "${RUN_LOG}"; then
  emit_result "PASS"
  exit 0
fi

if [[ ${dvsim_rc} -eq 0 ]]; then
  emit_result "PASS"
  exit 0
fi

if [[ -f "${RUN_LOG}" ]]; then
  tail -n 80 "${RUN_LOG}"
elif [[ -f "${BUILD_LOG}" ]]; then
  tail -n 80 "${BUILD_LOG}"
else
  tail -n 80 "${DVSIM_LOG}" 2>/dev/null || true
fi

if [[ ${dvsim_rc} -eq 124 ]]; then
  echo "[ERROR] dvsim timed out after 1800s"
fi
emit_result "FAIL"
exit 1
