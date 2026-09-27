#!/bin/bash
set -euo pipefail

cd /home/opentitan

RESULT_TEST_NAME="aes_cipher_ctr_redun_idle"
HWE_TEST_NAME="hwe_pr16445_aes_cipher_ctr_redun_idle"
HWE_VSEQ_NAME="${HWE_TEST_NAME}_vseq"
HWE_VSEQ_FILE="hw/ip/aes/dv/env/seq_lib/${HWE_VSEQ_NAME}.sv"
SCRATCH_ROOT="/home/opentitan/.scratch"
TMP_ROOT="/home/opentitan/.tmp"

RESULT_RC=1
RESULT_PRINTED=0

print_result() {
  echo "HWE_BENCH_RESULTS_START"
  if [ "${RESULT_RC}" -eq 0 ]; then
    echo "TEST: ${RESULT_TEST_NAME} ... PASS"
  else
    echo "TEST: ${RESULT_TEST_NAME} ... FAIL"
  fi
  echo "HWE_BENCH_RESULTS_END"
  RESULT_PRINTED=1
}

cleanup() {
  local rc=$?

  if [ "${RESULT_PRINTED}" -eq 0 ]; then
    if [ "${rc}" -ne 0 ] && [ "${RESULT_RC}" -eq 0 ]; then
      RESULT_RC="${rc}"
    fi
    print_result
  fi
}

trap cleanup EXIT

mkdir -p "${TMP_ROOT}" "${SCRATCH_ROOT}"
export TMPDIR="${TMP_ROOT}"
export PATH="/tools/verible/bin:/tools/riscv/bin:${PATH}"

python3 - "${HWE_TEST_NAME}" "${HWE_VSEQ_NAME}" <<'PY'
from pathlib import Path
import sys

test_name, vseq_name = sys.argv[1:3]


def replace_once(path_str: str, marker: str, insertion: str, guard: str) -> None:
    path = Path(path_str)
    text = path.read_text()
    if guard in text:
        return
    if marker not in text:
        raise SystemExit(f"Failed to find insertion point in {path_str}")
    path.write_text(text.replace(marker, insertion + marker, 1))


test_entry = f"""    {{
      name: {test_name}
      uvm_test: aes_fi_test
      uvm_test_seq: {vseq_name}
      reseed: 1
      run_timeout_mins: 1 // Short test; if not done within 1 min, something's wrong.
    }}
"""

replace_once(
    "hw/ip/aes/dv/aes_base_sim_cfg.hjson",
    "    {\n      name: aes_core_fi\n",
    test_entry,
    f"name: {test_name}",
)

core_entry = f"      - seq_lib/{vseq_name}.sv: {{is_include_file: true}}\n"
replace_once(
    "hw/ip/aes/dv/env/aes_env.core",
    "      - seq_lib/aes_core_fi_vseq.sv: {is_include_file: true}\n",
    core_entry,
    core_entry.strip(),
)

vseq_entry = f"`include \"{vseq_name}.sv\"\n"
replace_once(
    "hw/ip/aes/dv/env/seq_lib/aes_vseq_list.sv",
    "`include \"aes_core_fi_vseq.sv\"\n",
    vseq_entry,
    vseq_entry.strip(),
)

helper = """  function automatic int get_target_by_name(string signal_name);
    foreach (intf_array[i]) begin
      if (check_target_name(intf_array[i], signal_name)) begin
        return i;
      end
    end
    foreach (intf_mul_array[i]) begin
      if (check_target_name(intf_mul_array[i], signal_name)) begin
        return intf_array.size() + i;
      end
    end
    return -1;
  endfunction

"""

replace_once(
    "hw/ip/aes/dv/err_injection_if/fi_cipher_if.sv",
    "  // check which array we need to access and force or releae\n",
    helper,
    "function automatic int get_target_by_name(string signal_name);",
)
PY

cat > "${HWE_VSEQ_FILE}" <<EOF
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class ${HWE_VSEQ_NAME} extends aes_base_vseq;
  \`uvm_object_utils(${HWE_VSEQ_NAME})
  \`uvm_object_new

  localparam bit FORCE = 0;
  localparam bit RELEASE = 1;

  localparam int IdleFaultRail = Sp2VWidth - 1;
  localparam bit [31:0] RndCtrFaultValue = 32'h1;
  localparam string RndCtrSignalName = "rnd_ctr_o";

  task body();
    bit saw_alert = 0;
    int target;

    target = cfg.aes_cipher_control_fi_vif[IdleFaultRail].get_target_by_name(RndCtrSignalName);
    if (target < 0) begin
      \`uvm_fatal(\`gfn, \$sformatf("Failed to resolve target %s on cipher FI interface %0d",
                                  RndCtrSignalName, IdleFaultRail))
    end

    \`uvm_info(\`gfn, "Injecting a round-counter fault into the last idle cipher-control rail",
              UVM_LOW)

    wait(cfg.clk_rst_vif.rst_n);
    \`DV_WAIT(cfg.aes_cipher_control_fi_vif[IdleFaultRail].aes_cipher_ctrl_cs ==
             aes_pkg::CIPHER_CTRL_IDLE)
    cfg.clk_rst_vif.wait_clks(5);

    cfg.aes_cipher_control_fi_vif[IdleFaultRail].force_signal(target, FORCE, RndCtrFaultValue);

    fork
      begin
        while (!cfg.m_alert_agent_cfg["fatal_fault"].vif.is_alert_handshaking()) begin
          cfg.clk_rst_vif.wait_clks(1);
        end
        cfg.m_alert_agent_cfg["fatal_fault"].vif.wait_ack_complete();
        saw_alert = 1;
      end
      begin
        cfg.clk_rst_vif.wait_clks(50);
      end
    join_any
    disable fork;

    if (!saw_alert) begin
      \`uvm_fatal(\`gfn, "Timed out waiting for fatal_fault after idle rnd_ctr fault injection")
    end

    apply_resets_concurrently();
    cfg.aes_cipher_control_fi_vif[IdleFaultRail].force_signal(target, RELEASE, RndCtrFaultValue);
    dut_init("HARD");
  endtask : body
endclass
EOF

set +e
timeout 1800 ./util/dvsim/dvsim.py hw/ip/aes/dv/aes_no_masking_sim_cfg.hjson \
  -i "${HWE_TEST_NAME}" \
  -t vcs \
  --local \
  --max-parallel 1 \
  --scratch-root "${SCRATCH_ROOT}" \
  --purge \
  --fixed-seed 1 \
  --build-seed 1
RESULT_RC=$?
set -e

print_result
exit "${RESULT_RC}"
