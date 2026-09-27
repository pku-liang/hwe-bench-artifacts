#!/bin/bash
set -euo pipefail

cd /home/opentitan

source /etc/opentitan_tools_path.sh >/dev/null 2>&1 || true

print_result() {
  local rc=$?
  trap - EXIT
  echo "HWE_BENCH_RESULTS_START"
  if [[ ${rc} -eq 0 ]]; then
    echo "TEST: kmac_prefix_regwen_lock ... PASS"
  else
    echo "TEST: kmac_prefix_regwen_lock ... FAIL"
  fi
  echo "HWE_BENCH_RESULTS_END"
  exit "${rc}"
}

trap print_result EXIT

TB_DIR=/home/opentitan/.tb_kmac_prefix_lock
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/kmac_prefix_regwen_lock_vseq.sv" <<'SVEOF'
class kmac_prefix_regwen_lock_vseq extends kmac_smoke_vseq;
  `uvm_object_utils(kmac_prefix_regwen_lock_vseq)
  `uvm_object_new

  constraint single_trans_c {
    num_trans == 1;
  }

  constraint force_kmac_c {
    kmac_en == 1;
    key_len == Key128;
    strength == sha3_pkg::L128;
    output_len == 32;
    msg.size() == 4;
  }

  task body();
    bit [TL_DW-1:0] orig_prefix0;
    bit [TL_DW-1:0] mutated_prefix0;
    bit [TL_DW-1:0] observed_prefix0;
    uvm_reg prefix0_csr;

    kmac_init();
    set_prefix();
    write_key_shares();

    prefix0_csr = ral.get_reg_by_name("prefix_0");
    csr_rd(.ptr(prefix0_csr), .value(orig_prefix0));

    issue_cmd(CmdStart);
    wait (cfg.kmac_vif.idle_o != prim_mubi_pkg::MuBi4True);
    cfg.clk_rst_vif.wait_clks(1);

    mutated_prefix0 = orig_prefix0 ^ 32'h00ff_00ff;
    if (mutated_prefix0 == orig_prefix0) mutated_prefix0 = orig_prefix0 ^ 32'hff00_ff00;

    csr_wr(.ptr(prefix0_csr), .value(mutated_prefix0));
    csr_utils_pkg::wait_no_outstanding_access();
    csr_rd(.ptr(prefix0_csr), .value(observed_prefix0), .backdoor(1'b1));

    if (observed_prefix0 != orig_prefix0) begin
      `uvm_fatal(`gfn, $sformatf("prefix_0 changed while operation was active: expected 0x%0x got 0x%0x",
                                 orig_prefix0, observed_prefix0))
    end

    `uvm_info(`gfn, $sformatf("prefix_0 stayed locked at 0x%0x", observed_prefix0), UVM_LOW)

    // Reset after the lock check so the test ends cleanly without relying on later KMAC flow.
    dut_init("HARD");
  endtask : body
endclass : kmac_prefix_regwen_lock_vseq
SVEOF

if ! grep -q 'kmac_prefix_regwen_lock_vseq.sv' hw/ip/kmac/dv/env/seq_lib/kmac_vseq_list.sv; then
  printf '\n`include "/home/opentitan/.tb_kmac_prefix_lock/kmac_prefix_regwen_lock_vseq.sv"\n' \
    >> hw/ip/kmac/dv/env/seq_lib/kmac_vseq_list.sv
fi

cat > "${TB_DIR}/kmac_prefix_regwen_lock_sim_cfg.hjson" <<'CFGEOF'
{
  import_cfgs: ["{proj_root}/hw/ip/kmac/dv/kmac_unmasked_sim_cfg.hjson"]

  tests: [
    {
      name: kmac_prefix_regwen_lock
      uvm_test_seq: kmac_prefix_regwen_lock_vseq
      reseed: 1
    }
  ]
}
CFGEOF

LOG="${TB_DIR}/dvsim.log"
rm -f "${LOG}"

set +e
timeout 1800 ./util/dvsim/dvsim.py "${TB_DIR}/kmac_prefix_regwen_lock_sim_cfg.hjson" \
  -i kmac_prefix_regwen_lock \
  -t vcs \
  --build-seed 1 \
  --fixed-seed 1 \
  --max-parallel 1 \
  --scratch-root "${TB_DIR}/scratch" \
  --purge \
  2>&1 | tee "${LOG}"
rc=${PIPESTATUS[0]}
set -e

exit "${rc}"
