#!/bin/bash
cd /home/opentitan
set +e

TEST_NAME="lc_ctrl_state_cnt_sec_cm"
TB_ROOT="/home/opentitan/.tb_lc_ctrl_state_cnt_sec_cm"
LOG="$TB_ROOT/dvsim.log"

mkdir -p "$TB_ROOT"
rm -rf "$TB_ROOT/scratch"

cat > "$TB_ROOT/inject_runtime.py" <<'PY'
from pathlib import Path


def patch_env_cfg() -> None:
    path = Path("/home/opentitan/hw/ip/lc_ctrl/dv/env/lc_ctrl_env_cfg.sv")
    text = path.read_text(encoding="utf-8")
    needle = '    tl_intg_alert_name = "fatal_bus_integ_error";\n'
    insert = needle + '    sec_cm_alert_name = "fatal_state_error";\n'
    if 'sec_cm_alert_name = "fatal_state_error";' not in text:
        text = text.replace(needle, insert, 1)
        path.write_text(text, encoding="utf-8")


def patch_sim_cfg() -> None:
    path = Path("/home/opentitan/hw/ip/lc_ctrl/dv/lc_ctrl_sim_cfg.hjson")
    text = path.read_text(encoding="utf-8")
    alert_line = '                "{proj_root}/hw/dv/tools/dvsim/tests/alert_test.hjson",\n'
    sec_cm_line = '                "{proj_root}/hw/dv/tools/dvsim/tests/sec_cm_tests.hjson",\n'
    if sec_cm_line not in text:
        text = text.replace(alert_line, alert_line + sec_cm_line, 1)
    sim_tops_old = '  sim_tops: ["lc_ctrl_bind", "lc_ctrl_cov_bind"]\n'
    sim_tops_new = '  sim_tops: ["lc_ctrl_bind", "lc_ctrl_cov_bind", "sec_cm_prim_sparse_fsm_flop_bind"]\n'
    if "sec_cm_prim_sparse_fsm_flop_bind" not in text:
        text = text.replace(sim_tops_old, sim_tops_new, 1)
    path.write_text(text, encoding="utf-8")


def patch_base_vseq() -> None:
    path = Path("/home/opentitan/hw/ip/lc_ctrl/dv/env/seq_lib/lc_ctrl_base_vseq.sv")
    text = path.read_text(encoding="utf-8")

    localparam_marker = "  lc_ctrl_state_pkg::lc_cnt_e lc_cnt;\n"
    localparam_block = (
        localparam_marker
        + '  localparam string SecCmLcStateRegPath = "tb.dut.u_lc_ctrl_fsm.u_state_regs";\n'
        + '  localparam string SecCmLcCntRegPath = "tb.dut.u_lc_ctrl_fsm.u_cnt_regs";\n'
        + "  localparam int NumExpectedSecCmTargets = 2;\n"
    )
    if "SecCmLcStateRegPath" not in text:
        text = text.replace(localparam_marker, localparam_block, 1)

    tail_old = """  virtual function void clear_kmac_user_digest_share();
    while (cfg.m_kmac_app_agent_cfg.has_user_digest_share()) begin
      void'(cfg.m_kmac_app_agent_cfg.get_user_digest_share());
    end
  endfunction

endclass : lc_ctrl_base_vseq
"""
    tail_new = """  virtual function void clear_kmac_user_digest_share();
    while (cfg.m_kmac_app_agent_cfg.has_user_digest_share()) begin
      void'(cfg.m_kmac_app_agent_cfg.get_user_digest_share());
    end
  endfunction

  virtual task test_sec_cm_fi();
    sec_cm_pkg::sec_cm_base_if_proxy target_if_proxy_q[$];
    string found_paths[$];

    foreach (sec_cm_pkg::sec_cm_if_proxy_q[i]) begin
      sec_cm_pkg::sec_cm_base_if_proxy if_proxy = sec_cm_pkg::sec_cm_if_proxy_q[i];
      if (if_proxy.path == SecCmLcStateRegPath || if_proxy.path == SecCmLcCntRegPath) begin
        target_if_proxy_q.push_back(if_proxy);
        found_paths.push_back(if_proxy.path);
      end
    end

    `uvm_info(`gfn, $sformatf("Found targeted sec_cm proxies: %p", found_paths), UVM_LOW)
    `DV_CHECK_EQ_FATAL(target_if_proxy_q.size(), NumExpectedSecCmTargets,
                       $sformatf("Expected %0d targeted sec_cm proxies (%s, %s), got %p",
                                 NumExpectedSecCmTargets, SecCmLcStateRegPath,
                                 SecCmLcCntRegPath, found_paths))

    dut_init("HARD");
    foreach (target_if_proxy_q[i]) begin
      sec_cm_pkg::sec_cm_base_if_proxy if_proxy = target_if_proxy_q[i];
      `uvm_info(`gfn, $sformatf("Injecting sec_cm fault into %s", if_proxy.path), UVM_LOW)
      sec_cm_fi_ctrl_svas(if_proxy, .enable(0));
      sec_cm_inject_fault(if_proxy);
      if ($urandom_range(0, 1)) sec_cm_restore_fault(if_proxy);
      check_sec_cm_fi_resp(if_proxy);
      sec_cm_fi_ctrl_svas(if_proxy, .enable(1));
      dut_init("HARD");
    end
  endtask : test_sec_cm_fi

endclass : lc_ctrl_base_vseq
"""
    if "virtual task test_sec_cm_fi();" not in text:
        text = text.replace(tail_old, tail_new, 1)

    path.write_text(text, encoding="utf-8")


patch_env_cfg()
patch_sim_cfg()
patch_base_vseq()
PY

python "$TB_ROOT/inject_runtime.py"

timeout 1800 python util/dvsim/dvsim.py \
  hw/ip/lc_ctrl/dv/lc_ctrl_sim_cfg.hjson \
  -i lc_ctrl_sec_cm \
  -t vcs \
  --fixed-seed 1 \
  --reseed 1 \
  --local \
  --scratch-root "$TB_ROOT/scratch" \
  >"$LOG" 2>&1
rc=$?

if [ $rc -eq 0 ]; then
  result="PASS"
else
  result="FAIL"
fi

echo "HWE_BENCH_RESULTS_START"
echo "TEST: ${TEST_NAME} ... ${result}"
echo "HWE_BENCH_RESULTS_END"
exit $rc
