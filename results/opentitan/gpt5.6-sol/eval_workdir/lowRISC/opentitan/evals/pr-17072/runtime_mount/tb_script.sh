#!/bin/bash
set -u -o pipefail

TEST_NAME="sram_ctrl_lc_escalation_rmw_escalation"
TB_ROOT="/home/opentitan/.tb_sram_ctrl_lc_esc_repro"
PATCH_FILE="${TB_ROOT}/pr17065.patch"
LOG_FILE="${TB_ROOT}/dvsim.log"

finish() {
  local rc=$?
  local status="FAIL"
  if [ "${rc}" -eq 0 ]; then
    status="PASS"
  fi
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TEST_NAME} ... ${status}"
  echo "HWE_BENCH_RESULTS_END"
}

trap finish EXIT

cd /home/opentitan || exit 1

rm -rf "${TB_ROOT}"
mkdir -p "${TB_ROOT}"

cat > "${PATCH_FILE}" <<'PATCH'
diff --git a/hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_base_vseq.sv b/hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_base_vseq.sv
index 45b8d8d51e..050892fa2c 100644
--- a/hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_base_vseq.sv
+++ b/hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_base_vseq.sv
@@ -31,17 +31,21 @@ class sram_ctrl_base_vseq #(parameter int AddrWidth = `SRAM_ADDR_WIDTH) extends
 
   virtual task apply_reset(string kind = "HARD");
     cfg.lc_vif.init();
-    super.apply_reset(kind);
+    fork
+      super.apply_reset(kind);
+      if (kind == "HARD") begin
+        cfg.otp_clk_rst_vif.apply_reset();
+      end
+    join
     cfg.exec_vif.init();
-    if (kind == "HARD") begin
-      cfg.otp_clk_rst_vif.apply_reset();
-    end
   endtask
 
   virtual task apply_resets_concurrently(int reset_duration_ps = 0);
+    cfg.lc_vif.init();
     cfg.otp_clk_rst_vif.drive_rst_pin(0);
     super.apply_resets_concurrently(cfg.otp_clk_rst_vif.clk_period_ps);
     cfg.otp_clk_rst_vif.drive_rst_pin(1);
+    cfg.exec_vif.init();
   endtask
 
   virtual task dut_shutdown();
@@ -159,7 +163,8 @@ class sram_ctrl_base_vseq #(parameter int AddrWidth = `SRAM_ADDR_WIDTH) extends
                            bit en_ifetch = 0,
                            bit wait_complete = 1,
                            bit not_use_last_addr = 0,
-                           bit exp_err_rsp = 0);
+                           bit exp_err_rsp = 0,
+                           bit check_rsp = 1);
     bit [TL_DW-1:0] data;
     bit [TL_AW-1:0] addr;
     mubi4_t instr_type;
@@ -188,7 +193,7 @@ class sram_ctrl_base_vseq #(parameter int AddrWidth = `SRAM_ADDR_WIDTH) extends
                         .mask(get_rand_mask(write)),
                         .write(write),
                         .blocking(blocking),
-                        .check_rsp(!en_ifetch),
+                        .check_rsp(!en_ifetch & check_rsp),
                         .exp_err_rsp(exp_err_rsp),
                         .instr_type(instr_type),
                         .tl_sequencer_h(p_sequencer.tl_sequencer_hs[cfg.sram_ral_name]),
diff --git a/hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_lc_escalation_vseq.sv b/hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_lc_escalation_vseq.sv
index e76082fb84..91e1e16a47 100644
--- a/hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_lc_escalation_vseq.sv
+++ b/hw/ip/sram_ctrl/dv/env/seq_lib/sram_ctrl_lc_escalation_vseq.sv
@@ -33,23 +33,35 @@ class sram_ctrl_lc_escalation_vseq extends sram_ctrl_multiple_keys_vseq;
 
   virtual task body();
     repeat (num_trans) begin
-      req_mem_init();
+      if ($urandom_range(0, 1)) begin
+        req_mem_init();
+      end else begin
+        // without init, design returns invalid integrity
+        cfg.disable_d_user_data_intg_check_for_passthru_mem = 1;
+      end
 
-      do_rand_ops(.num_ops($urandom_range(10, 100)), .blocking(0), .abort(0),
-                  .wait_complete(1));
-
-      // any non-off value is treated as true
-      cfg.lc_vif.drive_lc_esc_en(get_rand_lc_tx_val(.t_weight(1),
-                                                    .f_weight(0),
-                                                    .other_weight(1)));
-      // After escalation, key becomes invalid and design returns invalid integrity
-      cfg.disable_d_user_data_intg_check_for_passthru_mem = 1;
+      fork
+        begin
+          // lc_esc happens in parallel, some rsp may fail, skipping check it in vseq.
+          do_rand_ops(.num_ops($urandom_range(10, 100)), .blocking(0), .abort(0),
+                      .wait_complete(1), .check_rsp(0));
+        end
+        begin
+          cfg.clk_rst_vif.wait_clks($urandom_range(1, 100));
+          // any non-off value is treated as true
+          cfg.lc_vif.drive_lc_esc_en(get_rand_lc_tx_val(.t_weight(1),
+                                                        .f_weight(0),
+                                                        .other_weight(1)));
+          // After escalation, key becomes invalid and design returns invalid integrity
+          cfg.disable_d_user_data_intg_check_for_passthru_mem = 1;
 
-      `uvm_info(`gfn, "Esc_en is on", UVM_MEDIUM);
+          `uvm_info(`gfn, "Esc_en is on", UVM_MEDIUM);
 
-      // after escalation request is seen, it takes 3 cycles to propagate from
-      // `sram_ctrl` to the `prim_1p_ram_scr`, and 1 more cycle to update the CSRs
-      cfg.clk_rst_vif.wait_clks(LC_ESCALATION_PROPAGATION_CYCLES + 1);
+          // after escalation request is seen, it takes 3 cycles to propagate from
+          // `sram_ctrl` to the `prim_1p_ram_scr`, and 1 more cycle to update the CSRs
+          cfg.clk_rst_vif.wait_clks(LC_ESCALATION_PROPAGATION_CYCLES + 1);
+        end
+      join
 
       fork
         begin
@@ -69,16 +81,12 @@ class sram_ctrl_lc_escalation_vseq extends sram_ctrl_multiple_keys_vseq;
           end
           // read out STATUS csr, scoreboard will check that proper updates have been made
           csr_rd(.ptr(ral.status), .value(status));
-          csr_wr(.ptr(ral.status), .value(status));
 
           `uvm_info(`gfn,
             $sformatf("Performing random memory accesses after LC escalation request"),
             UVM_MEDIUM)
           do_rand_ops(.num_ops($urandom_range(10, 100)), .blocking(0), .exp_err_rsp(1),
                       .wait_complete(1));
-
-          // reset to get the DUT out of terminal state
-          apply_reset();
         end
         begin
           // randomly drop the escalation request, should remain latched by design
@@ -88,6 +96,11 @@ class sram_ctrl_lc_escalation_vseq extends sram_ctrl_multiple_keys_vseq;
           `uvm_info(`gfn, "Esc_en is off", UVM_MEDIUM);
         end
       join
+      // reset to get the DUT out of terminal state
+      apply_resets_concurrently();
+      // delay to avoid race condition when sending item and checking no item after reset occur
+      // at the same time
+      #1ps;
     end
   endtask
 endclass
diff --git a/hw/ip/sram_ctrl/dv/env/sram_ctrl_scoreboard.sv b/hw/ip/sram_ctrl/dv/env/sram_ctrl_scoreboard.sv
index 722c5a9711..1294e5a2ab 100644
--- a/hw/ip/sram_ctrl/dv/env/sram_ctrl_scoreboard.sv
+++ b/hw/ip/sram_ctrl/dv/env/sram_ctrl_scoreboard.sv
@@ -19,15 +19,17 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
   // this bit goes high for the duration of memory initialization
   bit in_init = 0;
 
-  // This bit goes high as soon as a LC escalation request is seen on the interface,
-  // and goes low once the scoreboard has finished all internal handling logic up to
-  // resetting the key and nonce (one cycle after `exp_status` is updated).
-  bit handling_lc_esc;
-
-  // this bit goes high immediately after waiting for
-  // LC_ESCALATION_PROPAGATION_DELAY cycles, to signal that
-  // the LC escalation has finished propagating through the design
-  bit status_lc_esc;
+  // this bit is set to EscPending after lc_esc occurs, to signal that
+  // the LC escalation may or may not be propagated to the design.
+  // During EscPending, ignore checking data and d_error.
+  // After we see d_error is set, we know LC escalation has finished propagating,
+  // so set it to `EscFinal`.
+  typedef enum {
+    EscNone    = 0,
+    EscPending = 1,
+    EscFinal   = 2
+  } lc_esc_status_type;
+  lc_esc_status_type status_lc_esc;
 
   // path for backdoor access
   string write_en_path;
@@ -145,7 +147,10 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
       is_tl_err = !allow_ifetch;
     end
 
-    if (status_lc_esc) is_tl_err |= 1;
+    if (status_lc_esc == EscPending && item.d_error) begin
+      status_lc_esc = EscFinal;
+    end
+    if (status_lc_esc == EscFinal) is_tl_err |= 1;
 
     if (channel == DataChannel && is_tl_err) begin
       `DV_CHECK_EQ(item.d_error, 1,
@@ -241,7 +246,7 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
       end
       item = write_item_q.pop_front();
 
-      while (!write_en && !status_lc_esc) begin
+      while (!write_en && status_lc_esc == EscNone) begin
         cfg.clk_rst_vif.wait_n_clks(1);
         `DV_CHECK(uvm_hdl_read(write_en_path, write_en))
       end
@@ -257,10 +262,6 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
       // the data should be settled after posedge. Wait for a 1ps to avoid race condition
       cfg.clk_rst_vif.wait_clks(1);
       #1ps;
-      if (handling_lc_esc) begin
-        `uvm_info(`gfn, "skip checking the write due to escalation", UVM_MEDIUM)
-        continue;
-      end
 
       mem_bkdr_scb.write_finish(decrypt_addr, item.mask);
       `uvm_info(`gfn, $sformatf("Currently num of pending write items is %0d", write_item_q.size),
@@ -323,7 +324,7 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
       #1;
       // if we are in escalated state, scr_key_seed_valid will always stay low. otherwise
       // we can set the init done flag here.
-      exp_status[SramCtrlInitDone] = status_lc_esc ? 0 : 1;
+      exp_status[SramCtrlInitDone] = status_lc_esc != EscNone ? 0 : 1;
       in_init = 0;
       `uvm_info(`gfn, "dropped in_init", UVM_MEDIUM)
     end
@@ -335,26 +336,13 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
       wait(cfg.lc_vif.lc_esc_en != lc_ctrl_pkg::Off);
       `uvm_info(`gfn, "LC escalation request detected", UVM_MEDIUM)
 
-      // clear exp_mem, scramble is changed due to escalation.
-      exp_mem[cfg.sram_ral_name].init();
-
-      handling_lc_esc = 1;
-
-      // escalation signal needs 3 cycles to be propagated through the DUT
-      cfg.clk_rst_vif.wait_clks(LC_ESCALATION_PROPAGATION_CYCLES);
+      cfg.clk_rst_vif.wait_clks(1);
 
-      // signal that the escalation propagation has finished.
-      //
-      // updated control signals should now be broadcast from `sram_ctrl`
-      // to the rest of the SRAM subsystem
-      status_lc_esc = 1;
+      // signal that the LC escalation may be propagated to the design.
+      status_lc_esc = EscPending;
 
-      // Though the updated STATUS fields, key, and nonce are available
-      // LC_ESCALATION_PROPAGATION_CYCLES after detecting an escalation request,
-      // these values only become valid on the cycle after that.
-      //
-      // We wait a cycle here so the invalid values do not corrupt scoreboard state.
-      cfg.clk_rst_vif.wait_clks(1);
+      // clear exp_mem, scramble is changed due to escalation.
+      exp_mem[cfg.sram_ral_name].init();
 
       exp_status[SramCtrlEscalated]       = 1;
       exp_status[SramCtrlScrKeySeedValid] = 0;
@@ -364,37 +352,13 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
       // escalation resets the key and nonce back to defaults
       reset_key_nonce();
 
-      // insert a small delay before dropping `handling_lc_esc`.
-      //
-      // This indicates that the scoreboard is done handling the internal updates required
-      // by an escalation request.
-      //
-      // However, this also has the effect of letting us handle a particularly tricky edge
-      // case where a memory request is sent on the cycle before `status_lc_esc` goes high.
-      // (see issue lowRISC/opentitan#5590).
-      //
-      // In this scenario, the `sram_tl_d_chan_fifo` will get the valid response tl_seq_item from
-      // the SRAM's TL response channel.
-      // As per issue #5590, even though the response is perfectly valid, any read data will be
-      // corrupted/incorrect due to the key input to `PRINCE` switching mid-way through keystream
-      // generation.
-      // This means that there will be a valid `sram_trans_t` item in `addr_phase_mbox` that we need
-      // to ignore as it will be corrupted, so we use `handling_lc_esc` as an indicator of when we
-      // can safely throw an error if an unexpected `tl_seq_item` is received by the
-      // `sram_tl_d_chan_fifo`.
-      //
-      // Again as per #5590, even if a write is performed successfully in this edge case it is ok to
-      // ignore it - we technically do not care about the write as the SRAM must be reset anyways
-      // before any more valid accesses can be made.
-      #1 handling_lc_esc = 0;
-
       // lc escalation status will be dropped after reset, no further action needed
       wait(cfg.lc_vif.lc_esc_en == lc_ctrl_pkg::Off);
 
-      // there could be up to 4 transactions accepted but not compared due to escalation
-      // 2 transactions are due to outstanding, 2 transactions are finished but we skip checking
-      // due to key changed after escalation
-      `DV_CHECK_LE(mem_bkdr_scb.read_item_q.size + mem_bkdr_scb.write_item_q.size, 4)
+      // there could be up to 6 transactions accepted but not compared due to escalation
+      // 2 transactions are due to outstanding, allow another 4 pending items in the queue
+      // as we skip checking them when lc_esc happens
+      `DV_CHECK_LE(mem_bkdr_scb.read_item_q.size + mem_bkdr_scb.write_item_q.size, 6)
 
       // sample coverage
       if (cfg.en_cov) begin
@@ -407,10 +371,13 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
   virtual task process_sram_tl_a_chan_item(tl_seq_item item);
     `uvm_info(`gfn, $sformatf("Received sram_tl_a_chan item:\n%0s", item.sprint()), UVM_HIGH)
 
-    `DV_CHECK_EQ(in_key_req, 0, "No item is accepted during key req")
-    `DV_CHECK_EQ(in_init, 0, "No item is accepted during init")
-
-    if (cfg.en_cov) cov.subword_access_cg.sample(item.is_write(), item.a_mask);
+    // when esc occurs, access can be finished immediately with d_error, even if key req or
+    // init is ongoing.
+    if (status_lc_esc == EscNone) begin
+      `DV_CHECK_EQ(in_key_req, 0, "No item is accepted during key req")
+      `DV_CHECK_EQ(in_init, 0, "No item is accepted during init")
+      if (cfg.en_cov) cov.subword_access_cg.sample(item.is_write(), item.a_mask);
+    end
 
     if (item.is_write()) begin
       mem_bkdr_scb.write_start(simplify_addr(item.a_addr), item.a_data, item.a_mask);
@@ -429,17 +396,7 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
     `DV_CHECK_EQ(in_key_req, 0, "No item is accepted during key req")
     `DV_CHECK_EQ(in_init, 0, "No item is accepted during init")
 
-    // See the explanation in `process_lc_escalation()` as to why we use `handling_lc_esc`.
-    //
-    // Excepting this edge case, detecting any other item in the `addr_phase_mbox` indicates that
-    // a TLUL response has been seen from the SRAM even though it hasn't been processed by
-    // `process_sram_tl_a_chan_item()`. This means one of two things:
-    //
-    // 1) There is a bug in the scoreboard.
-    //
-    // 2) There is a bug in the design and the SRAM is actually servicing memory requests
-    //    while in the terminal escalated state.
-    if (!status_lc_esc && !item.is_write()) begin
+    if (status_lc_esc == EscNone && !item.is_write()) begin
       mem_bkdr_scb.read_finish(item.d_data, simplify_addr(item.a_addr), item.a_mask);
     end
   endtask
@@ -469,11 +426,11 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
 
       // sample coverage on seed_valid
       if (cfg.en_cov) begin
-        cov.key_seed_valid_cg.sample(status_lc_esc, seed_valid);
+        cov.key_seed_valid_cg.sample(status_lc_esc == EscFinal, seed_valid);
       end
 
       // if we are in escalated state, key_valid and scr_key_seed_valid will remain low
-      if (!status_lc_esc) begin
+      if (status_lc_esc == EscNone) begin
         exp_status[SramCtrlScrKeyValid]     = 1;
         exp_status[SramCtrlScrKeySeedValid] = seed_valid;
       end
@@ -587,10 +544,13 @@ class sram_ctrl_scoreboard #(parameter int AddrWidth = 10) extends cip_base_scor
     mem_bkdr_scb.reset();
     mem_bkdr_scb.update_key(key, nonce);
     exp_status = '0;
-    handling_lc_esc = 0;
-    status_lc_esc = 0;
     write_item_q.delete();
     exp_mem[cfg.sram_ral_name].init();
+
+    // Once esc happens, vseq will send enough transaction to make sure d_error occurs
+    // so that scb updates to EscFinal
+    `DV_CHECK_NE(status_lc_esc, EscPending)
+    status_lc_esc = EscNone;
   endfunction
 
   function void check_phase(uvm_phase phase);
PATCH

if ! patch --batch -p1 < "${PATCH_FILE}"; then
  exit 1
fi

./util/dvsim/dvsim.py hw/ip/sram_ctrl/dv/sram_ctrl_ret_sim_cfg.hjson \
  -i sram_ctrl_lc_escalation \
  -t vcs \
  --fixed-seed 3802734661 \
  --build-seed 3802734661 \
  --local \
  --max-parallel 1 \
  --build-timeout-mins 20 \
  --run-timeout-mins 10 \
  --print-interval 30 \
  --purge \
  --scratch-root "${TB_ROOT}" \
  2>&1 | tee "${LOG_FILE}"

exit "${PIPESTATUS[0]}"
