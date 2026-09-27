#!/bin/bash
set -euo pipefail

cd /home/opentitan

TEST_NAME=flash_ctrl_fifo_ctr_redun
RESULT_EMITTED=0

emit_result() {
  local status="$1"
  RESULT_EMITTED=1
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

on_exit() {
  local rc=$?
  if [[ $RESULT_EMITTED -eq 0 ]]; then
    if [[ $rc -eq 0 ]]; then
      emit_result "PASS"
    else
      emit_result "FAIL"
    fi
  fi
}

trap on_exit EXIT

if [[ -f /etc/opentitan_tools_path.sh ]]; then
  # Restore tool paths added by prepare_script.
  source /etc/opentitan_tools_path.sh
fi

TB_DIR=/home/opentitan/.tb_flash_ctrl_fifo_ctr_redun
VSEQ_LIST=/home/opentitan/hw/ip/flash_ctrl/dv/env/seq_lib/flash_ctrl_vseq_list.sv

mkdir -p "$TB_DIR"

cat > "$TB_DIR/flash_ctrl_fifo_ctr_redun_vseq.sv" <<'EOF'
class flash_ctrl_fifo_ctr_redun_vseq extends flash_ctrl_common_vseq;
  `uvm_object_utils(flash_ctrl_fifo_ctr_redun_vseq)
  `uvm_object_new

  localparam string TargetAlert = "fatal_std_err";
  localparam string TargetPath =
      "tb.dut.u_to_rd_fifo.u_rspfifo.gen_normal_fifo.u_fifo_cnt.gen_secure_ptrs.u_wptr.up_cnt_q[0]";

  virtual task pre_start();
    expect_fatal_alerts = 1'b1;
    super.pre_start();
  endtask

  virtual task body();
    uvm_hdl_data_t orig_value;
    uvm_hdl_data_t force_value;

    cfg.clk_rst_vif.wait_clks(5);
    `DV_CHECK_FATAL(uvm_hdl_check_path(TargetPath),
                    $sformatf("Missing expected secure FIFO path: %0s", TargetPath))
    `DV_CHECK_FATAL(uvm_hdl_read(TargetPath, orig_value),
                    $sformatf("Failed to read %0s", TargetPath))

    $assertoff(0, "tb.dut.u_to_rd_fifo.u_rspfifo.DataKnown_A");
    $assertoff(0, "tb.dut.u_to_rd_fifo.u_rspfifo.DepthKnown_A");
    $assertoff(0, "tb.dut.u_to_rd_fifo.u_rspfifo.RvalidKnown_A");
    $assertoff(0, "tb.dut.u_to_rd_fifo.u_rspfifo.WreadyKnown_A");

    force_value = orig_value ^ 1;
    `DV_CHECK_FATAL(uvm_hdl_force(TargetPath, force_value),
                    $sformatf("Failed to force %0s", TargetPath))
    cfg.clk_rst_vif.wait_clks(2);
    `DV_CHECK_FATAL(uvm_hdl_release(TargetPath),
                    $sformatf("Failed to release %0s", TargetPath))

    wait_alert_trigger(TargetAlert, .wait_complete(1));
    cfg.clk_rst_vif.wait_clks(10);
    dut_init("HARD");
    $asserton(0, "tb.dut.u_to_rd_fifo.u_rspfifo.DataKnown_A");
    $asserton(0, "tb.dut.u_to_rd_fifo.u_rspfifo.DepthKnown_A");
    $asserton(0, "tb.dut.u_to_rd_fifo.u_rspfifo.RvalidKnown_A");
    $asserton(0, "tb.dut.u_to_rd_fifo.u_rspfifo.WreadyKnown_A");
  endtask : body
endclass
EOF

if ! grep -q 'flash_ctrl_fifo_ctr_redun_vseq.sv' "$VSEQ_LIST"; then
  printf '\n`include "/home/opentitan/.tb_flash_ctrl_fifo_ctr_redun/flash_ctrl_fifo_ctr_redun_vseq.sv"\n' >> "$VSEQ_LIST"
fi

cat > "$TB_DIR/flash_ctrl_fifo_ctr_redun_sim_cfg.hjson" <<'EOF'
{
  import_cfgs: ["{proj_root}/hw/ip/flash_ctrl/dv/flash_ctrl_sim_cfg.hjson"]
  tests: [
    {
      name: flash_ctrl_fifo_ctr_redun
      uvm_test_seq: flash_ctrl_fifo_ctr_redun_vseq
      reseed: 1
      run_opts: ["+en_scb=0", "+test_timeout_ns=20000000"]
    }
  ]
}
EOF

rm -rf "$TB_DIR/scratch"

set +e
/usr/bin/timeout 1800 python ./util/dvsim/dvsim.py "$TB_DIR/flash_ctrl_fifo_ctr_redun_sim_cfg.hjson" \
  -i flash_ctrl_fifo_ctr_redun \
  -t vcs \
  --fixed-seed 1 \
  --build-seed 1 \
  --reseed 1 \
  --no-rerun \
  --max-parallel 1 \
  --scratch-root "$TB_DIR/scratch"
rc=$?
set -e

if [[ $rc -eq 0 ]]; then
  emit_result "PASS"
else
  emit_result "FAIL"
fi

exit $rc
