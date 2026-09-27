#!/bin/bash
cd /home/opentitan || exit 1
set +e
set -o pipefail

if [ -f /home/opentitan_tools/path.sh ]; then
  source /home/opentitan_tools/path.sh
fi

TEST_NAME="entropy_src_smoke"
TB_DIR="/home/opentitan/.tb_${TEST_NAME}"
BUILD_LOG="${TB_DIR}/dvsim.log"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/entropy_src_boot_phase_done_vseq.sv" <<'EOF'
class entropy_src_boot_phase_done_vseq extends entropy_src_smoke_vseq;
  `uvm_object_utils(entropy_src_boot_phase_done_vseq)
  `uvm_object_new

  task body();
    bit [31:0] debug_status;
    int unsigned wait_cnt;

    super.body();

    // Wait for boot-done to assert, then make sure it stays asserted.
    for (wait_cnt = 0; wait_cnt < 200; wait_cnt++) begin
      cfg.clk_rst_vif.wait_clks(5);
      csr_rd(.ptr(ral.debug_status), .value(debug_status), .backdoor(1));
      if (debug_status[17] === 1'b1) begin
        repeat (5) begin
          cfg.clk_rst_vif.wait_clks(5);
          csr_rd(.ptr(ral.debug_status), .value(debug_status), .backdoor(1));
          if (debug_status[17] !== 1'b1) begin
            `uvm_fatal(`gfn, "boot phase done deasserted before thresholds were updated")
          end
        end
        return;
      end
    end

    `uvm_fatal(`gfn, "boot phase done never asserted")
  endtask
endclass
EOF

cat > "$TB_DIR/entropy_src_vseq_list.sv" <<'EOF'
`include "/home/opentitan/hw/ip/entropy_src/dv/env/seq_lib/entropy_src_vseq_list.sv"
`include "entropy_src_boot_phase_done_vseq.sv"
EOF

timeout 1800 python util/dvsim/dvsim.py \
  hw/ip/entropy_src/dv/entropy_src_sim_cfg.hjson \
  -i entropy_src_smoke \
  -t vcs \
  --fixed-seed 1 \
  --scratch-root "$TB_DIR" \
  --build-opts "+incdir+${TB_DIR}" \
  --run-opts "+UVM_TEST_SEQ=entropy_src_boot_phase_done_vseq" \
  2>&1 | tee "$BUILD_LOG"
rc=${PIPESTATUS[0]}

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: entropy_src_smoke ... PASS"
else
  echo "TEST: entropy_src_smoke ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
