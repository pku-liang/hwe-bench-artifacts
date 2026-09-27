#!/bin/bash
set -euo pipefail

TEST_NAME="hmac_alert_handler_lpg_clkoff"

finish() {
  local rc=$?
  trap - EXIT
  echo "HWE_BENCH_RESULTS_START"
  if [ "$rc" -eq 0 ]; then
    echo "TEST: ${TEST_NAME} ... PASS"
  else
    echo "TEST: ${TEST_NAME} ... FAIL"
  fi
  echo "HWE_BENCH_RESULTS_END"
  exit "$rc"
}
trap finish EXIT

cd /home/opentitan
export PATH="/tools/riscv/bin:/tools/verible/bin:${PATH}"

patch_rules_python_wheel() {
  local outbase
  local wheel_py

  outbase=$(./bazelisk.sh info output_base)
  wheel_py=$(find "${outbase}/external/rules_python" \
    -path "*/python/pip_install/extract_wheels/lib/wheel.py" 2>/dev/null | head -n 1 || true)

  if [ -z "${wheel_py}" ]; then
    ./bazelisk.sh query //sw/device/tests:alert_handler_lpg_clkoff_test_sim_dv >/dev/null 2>&1 || true
    wheel_py=$(find "${outbase}/external/rules_python" \
      -path "*/python/pip_install/extract_wheels/lib/wheel.py" 2>/dev/null | head -n 1 || true)
  fi

  if [ -z "${wheel_py}" ]; then
    echo "rules_python wheel.py not found" >&2
    return 1
  fi

  python3 - "${wheel_py}" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text()

if "No METADATA found in wheel" not in text:
    if "import email" not in text:
        text = text.replace("import configparser\n", "import configparser\nimport email\n", 1)
    old = """    @property
    def metadata(self) -> pkginfo.Wheel:
        return pkginfo.get_metadata(self.path)
"""
    new = """    @property
    def metadata(self) -> pkginfo.Wheel:
        metadata = pkginfo.get_metadata(self.path)
        if metadata is not None and getattr(metadata, "name", None) and getattr(metadata, "version", None):
            return metadata

        with zipfile.ZipFile(self.path, "r") as whl:
            meta_files = sorted(
                n for n in whl.namelist() if n.endswith(".dist-info/METADATA") and n.count("/") == 1
            ) or sorted(n for n in whl.namelist() if n.endswith(".dist-info/METADATA"))
            if not meta_files:
                raise ValueError(f"No METADATA found in wheel: {self.path}")
            msg = email.message_from_string(whl.read(meta_files[0]).decode("utf-8", "replace"))

        class _FallbackMetadata:
            pass

        fallback = _FallbackMetadata()
        fallback.name = msg.get("Name")
        fallback.version = msg.get("Version")
        fallback.requires_dist = msg.get_all("Requires-Dist") or []
        return fallback
"""
    if old not in text:
        raise SystemExit("expected wheel.py metadata block not found")
    path.write_text(text.replace(old, new, 1))
PY

  ./bazelisk.sh shutdown >/dev/null 2>&1 || true
  rm -rf \
    "${outbase}/external/ot_python_deps" \
    "${outbase}/external/ot_python_wheels" \
    "${outbase}/external/+pip_deps_ot_python_deps" \
    2>/dev/null || true
}

inject_test_files() {
  mkdir -p /home/opentitan/.tb_hmac_fatal_lpg

  cp hw/top_earlgrey/dv/env/seq_lib/chip_sw_alert_handler_shorten_ping_wait_cycle_vseq.sv \
    /home/opentitan/.tb_hmac_fatal_lpg/orig_vseq.sv
  cp sw/device/tests/alert_handler_lpg_clkoff_test.c \
    /home/opentitan/.tb_hmac_fatal_lpg/orig_alert_handler_lpg_clkoff_test.c

  cat > hw/top_earlgrey/dv/env/seq_lib/chip_sw_alert_handler_shorten_ping_wait_cycle_vseq.sv <<'EOF'
// Copyright lowRISC contributors.
// Licensed under the Apache License, Version 2.0, see LICENSE for details.
// SPDX-License-Identifier: Apache-2.0

class chip_sw_alert_handler_shorten_ping_wait_cycle_vseq extends chip_sw_base_vseq;
  `uvm_object_utils(chip_sw_alert_handler_shorten_ping_wait_cycle_vseq)

  `uvm_object_new

  virtual task pre_start();
    // Reduce the ping wait cycle window to keep the DV runtime reasonable.
    void'(cfg.chip_vif.signal_probe_alert_handler_ping_timer_wait_cyc_mask_i(SignalProbeForce, 7));
    super.pre_start();
  endtask

  virtual task body();
    string signal_forced;

    super.body();

    `DV_WAIT(cfg.sw_logger_vif.printed_log == "Trigger fatal alert HMAC")
    signal_forced = "tb.dut.top_earlgrey.u_hmac.gen_alert_tx[0].u_prim_alert_sender.alert_req_i";
    `DV_CHECK(uvm_hdl_force(signal_forced, 1'b1))
    #200ns;
    `DV_CHECK(uvm_hdl_release(signal_forced))
  endtask

endclass
EOF

  sed -n '1,464p' \
    /home/opentitan/.tb_hmac_fatal_lpg/orig_alert_handler_lpg_clkoff_test.c \
    > sw/device/tests/alert_handler_lpg_clkoff_test.c

  cat >> sw/device/tests/alert_handler_lpg_clkoff_test.c <<'EOF'
// This function will run after every device reset.
bool test_main(void) {
  init_peripherals();

  const test_t *peripheral = &kPeripherals[1];
  bool is_cause = false;
  uint32_t polls = 0;

  alert_handler_config_peripherals(
      /*num_peripherals=*/1, /*first_peripheral=*/peripheral,
      /*ping_timeout=*/256);

  set_peripheral_clock(peripheral, kDifToggleEnabled);
  busy_spin_micros(100);

  LOG_INFO("Trigger fatal alert %s", peripheral->name);
  while (!is_cause && polls < 20000) {
    CHECK_DIF_OK(dif_alert_handler_alert_is_cause(
        &alert_handler, peripheral->alert_ids[0], &is_cause));
    if (!is_cause) {
      busy_spin_micros(1);
    }
    ++polls;
  }
  CHECK(is_cause, "Timed out waiting for initial HMAC fatal alert cause");

  set_peripheral_clock(peripheral, kDifToggleDisabled);
  CHECK_DIF_OK(
      dif_alert_handler_alert_acknowledge(&alert_handler, peripheral->alert_ids[0]));
  CHECK_DIF_OK(dif_alert_handler_alert_is_cause(
      &alert_handler, peripheral->alert_ids[0], &is_cause));
  CHECK(!is_cause, "Expected HMAC alert cause to clear after acknowledge");

  busy_spin_micros(100);
  set_peripheral_clock(peripheral, kDifToggleEnabled);
  busy_spin_micros(100);

  CHECK_DIF_OK(dif_alert_handler_alert_is_cause(
      &alert_handler, peripheral->alert_ids[0], &is_cause));
  CHECK(is_cause,
        "Expected HMAC fatal alert cause to reassert after clock restore");

  return true;
}
EOF
}

patch_rules_python_wheel
inject_test_files

timeout 1800s ./util/dvsim/dvsim.py \
  hw/top_earlgrey/dv/chip_sim_cfg.hjson \
  -i chip_sw_alert_handler_lpg_clkoff \
  -t vcs \
  --fixed-seed=1 \
  --build-seed=1 \
  --run-opts +bypass_alert_ready_to_end_check=1
