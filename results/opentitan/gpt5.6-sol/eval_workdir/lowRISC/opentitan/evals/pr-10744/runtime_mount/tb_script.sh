#!/bin/bash
set -uo pipefail
set +e

cd /home/opentitan

TEST_NAME="kmac_state_valid_gate"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
LOG_FILE="${TB_DIR}/dvsim.log"
CFG_FILE="${TB_DIR}/kmac_state_valid_cfg.hjson"

emit_result() {
  local status="$1"
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

python3 - <<'PY'
from pathlib import Path

root = Path("/home/opentitan")
tb_dir = Path("/home/opentitan/.tb_kmac_state_valid_gate")

(root / "hw/ip/kmac/dv/env/seq_lib/kmac_state_valid_gate_vseq.sv").write_text(
    r'''class kmac_state_valid_gate_vseq extends kmac_base_vseq;
  `uvm_object_utils(kmac_state_valid_gate_vseq)
  `uvm_object_new

  virtual task body();
    bit [TL_DW-1:0] word;
    uvm_hdl_data_t force_word;

    do_kmac_init = 0;
    dut_init();
    cfg.clk_rst_vif.wait_clks(5);

    if (!cfg.kmac_vif.idle_o) begin
      `uvm_fatal(`gfn, "kmac not idle")
    end

    force_word = 32'h1badb002;
    if (!uvm_hdl_force("tb.dut.reg_state[0][31:0]", force_word)) begin
      `uvm_fatal(`gfn, "failed to force reg_state word")
    end

    cfg.clk_rst_vif.wait_clks(2);
    tl_access(.addr(ral.get_addr_from_offset(KMAC_STATE_SHARE0_BASE)),
              .write(1'b0),
              .data(word));
    if (word !== 32'h0) begin
      `uvm_fatal(`gfn, $sformatf("STATE window leaked internal state: 0x%08h", word))
    end

    if (!uvm_hdl_release("tb.dut.reg_state[0][31:0]")) begin
      `uvm_fatal(`gfn, "failed to release reg_state")
    end
  endtask
endclass
''',
    encoding="utf-8",
)


def patch_once(path_str: str, old: str, new: str) -> None:
    path = root / path_str
    text = path.read_text(encoding="utf-8")
    if new in text:
        return
    if old not in text:
        raise SystemExit(f"missing anchor in {path}")
    path.write_text(text.replace(old, new, 1), encoding="utf-8")


patch_once(
    "hw/ip/kmac/dv/env/seq_lib/kmac_vseq_list.sv",
    '`include "kmac_stress_all_vseq.sv"\n',
    '`include "kmac_stress_all_vseq.sv"\n`include "kmac_state_valid_gate_vseq.sv"\n',
)
patch_once(
    "hw/ip/kmac/dv/env/kmac_env.core",
    "      - seq_lib/kmac_stress_all_vseq.sv: {is_include_file: true}\n",
    "      - seq_lib/kmac_stress_all_vseq.sv: {is_include_file: true}\n"
    "      - seq_lib/kmac_state_valid_gate_vseq.sv: {is_include_file: true}\n",
)

(tb_dir / "kmac_state_valid_cfg.hjson").write_text(
    """{
  import_cfgs: ["{proj_root}/hw/ip/kmac/dv/kmac_unmasked_sim_cfg.hjson"]
  tests: [
    {
      name: kmac_state_valid_gate
      uvm_test_seq: kmac_state_valid_gate_vseq
      reseed: 1
    }
  ]
}
""",
    encoding="utf-8",
)
PY
patch_rc=$?

if [[ ${patch_rc} -ne 0 ]]; then
  emit_result "FAIL"
  exit "${patch_rc}"
fi

timeout 1800 python3 util/dvsim/dvsim.py \
  "${CFG_FILE}" \
  -i "${TEST_NAME}" \
  -t vcs \
  --fixed-seed 1 \
  --reseed 1 \
  --local \
  --max-parallel 1 \
  --no-rerun \
  --scratch-root "${TB_DIR}" \
  2>&1 | tee "${LOG_FILE}"
rc=${PIPESTATUS[0]}

if [[ ${rc} -eq 0 ]]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit "${rc}"
