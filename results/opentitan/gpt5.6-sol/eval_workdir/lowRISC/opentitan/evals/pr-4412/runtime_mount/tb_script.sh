#!/bin/bash
cd /home/opentitan
set +e

TB_ROOT=/home/opentitan/.tb_kmac_idle_msgfifo
SEQ_FILE=hw/ip/kmac/dv/env/seq_lib/kmac_common_vseq.sv
CFG_FILE=hw/ip/kmac/dv/kmac_base_sim_cfg.hjson

python - <<'PY'
from pathlib import Path

seq_path = Path("/home/opentitan/hw/ip/kmac/dv/env/seq_lib/kmac_common_vseq.sv")
seq_text = seq_path.read_text(encoding="utf-8")
seq_append = """

class kmac_idle_msgfifo_hang_vseq extends kmac_base_vseq;
  `uvm_object_utils(kmac_idle_msgfifo_hang_vseq)

  `uvm_object_new

  virtual task body();
    bit [31:0] msg_fifo_addr;
    bit [31:0] wr_data = 32'h1badc0de;

    msg_fifo_addr = ral.default_map.get_base_addr() + 12'h800;

    tl_access(.addr(msg_fifo_addr),
              .write(1'b1),
              .data(wr_data),
              .mask('1),
              .check_rsp(1'b1),
              .exp_err_rsp(1'b0),
              .blocking(1'b1));

    cfg.clk_rst_vif.wait_clks(10);
    csr_rd_check(.ptr(ral.err_code),
                 .compare_value(32'h02000000),
                 .compare_mask(32'hff000000));
  endtask : body

endclass : kmac_idle_msgfifo_hang_vseq
"""
if "class kmac_idle_msgfifo_hang_vseq extends kmac_base_vseq;" not in seq_text:
    seq_path.write_text(seq_text.rstrip() + seq_append + "\n", encoding="utf-8")

cfg_path = Path("/home/opentitan/hw/ip/kmac/dv/kmac_base_sim_cfg.hjson")
cfg_text = cfg_path.read_text(encoding="utf-8")
cfg_needle = """    {
      name: "{variant}_smoke"
      uvm_test_seq: kmac_smoke_vseq
    }

    // TODO: add more tests here
"""
cfg_insert = """    {
      name: "{variant}_smoke"
      uvm_test_seq: kmac_smoke_vseq
    }
    {
      name: "kmac_idle_msgfifo_hang"
      uvm_test_seq: kmac_idle_msgfifo_hang_vseq
      reseed: 1
    }

    // TODO: add more tests here
"""
if 'name: "kmac_idle_msgfifo_hang"' not in cfg_text:
    cfg_text = cfg_text.replace(cfg_needle, cfg_insert)
    cfg_path.write_text(cfg_text, encoding="utf-8")
PY

rm -rf "$TB_ROOT"
mkdir -p "$TB_ROOT"

timeout 900s python util/dvsim/dvsim.py \
  hw/ip/kmac/dv/kmac_unmasked_sim_cfg.hjson \
  -t vcs \
  -i kmac_idle_msgfifo_hang \
  --fixed-seed 1 \
  --max-parallel 1 \
  --scratch-root "$TB_ROOT" \
  --branch tb_pr4412 \
  --print-interval 30 \
  --run-opts +en_scb=0
rc=$?

if [ "$rc" -eq 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: kmac_idle_msgfifo_hang ... PASS"
  echo "HWE_BENCH_RESULTS_END"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: kmac_idle_msgfifo_hang ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
fi

exit "$rc"
