#!/bin/bash
cd /home/opentitan || exit 1
set +e

TB_NAME="kmac_fifo_empty_status"
TB_ROOT="/home/opentitan/.tb_${TB_NAME}"
SEQ_DIR="hw/ip/kmac/dv/env/seq_lib"
SEQ_FILE="${SEQ_DIR}/kmac_fifo_empty_status_vseq.sv"
VSEQ_LIST="${SEQ_DIR}/kmac_vseq_list.sv"
ENV_CORE="hw/ip/kmac/dv/env/kmac_env.core"
LOG="${TB_ROOT}/dvsim.log"

mkdir -p "${TB_ROOT}"

cat > "${SEQ_FILE}" <<'EOF'
class kmac_fifo_empty_status_vseq extends kmac_base_vseq;
  `uvm_object_utils(kmac_fifo_empty_status_vseq)
  `uvm_object_new

  virtual task pre_start();
    do_kmac_init = 1'b0;
    super.pre_start();
  endtask

  virtual task body();
    bit [TL_DW-1:0] data;

    enable_intr = '0;
    enable_intr[KmacFifoEmpty] = 1'b1;
    kmac_en = 1'b0;
    xof_en = 1'b0;
    key_len = Key128;
    hash_mode = sha3_pkg::Sha3;
    strength = sha3_pkg::L224;
    msg_endian = 1'b0;
    state_endian = 1'b0;
    provide_sideload_key = 1'b0;
    reg_en_sideload = 1'b0;
    entropy_mode = EntropyModeSw;
    static_entropy_mode = EntropyModeSw;
    entropy_fast_process = 1'b0;
    entropy_ready = 1'b1;
    en_unsupported_modestrength = 1'b0;
    msg_mask = 1'b0;
    output_len = 28;
    keccak_block_size = 144;
    fname_len = 0;
    custom_str_len = 0;
    fname_arr = new[0];
    custom_str_arr = new[0];
    msg = new[0];
    kmac_err_type = kmac_pkg::ErrNone;
    hash_threshold = '0;
    hash_cnt_clr = 1'b0;
    entropy_req = 1'b0;
    entropy_timer_en = 1'b0;
    prescaler_val = '0;
    entropy_wait_timer = '0;

    kmac_init();

    csr_wr(.ptr(ral.intr_test), .value(1 << KmacFifoEmpty));
    cfg.clk_rst_vif.wait_clks(5);
    csr_rd(.ptr(ral.intr_state), .value(data));
    `DV_CHECK_EQ(data[KmacFifoEmpty], 1'b1)

    csr_wr(.ptr(ral.intr_state), .value(1 << KmacFifoEmpty));
    cfg.clk_rst_vif.wait_clks(5);
    csr_rd(.ptr(ral.intr_state), .value(data));
    `DV_CHECK_EQ(data[KmacFifoEmpty], 1'b1)

    csr_wr(.ptr(ral.intr_test), .value('0));
    cfg.clk_rst_vif.wait_clks(5);
    csr_rd(.ptr(ral.intr_state), .value(data));
    `DV_CHECK_EQ(data[KmacFifoEmpty], 1'b0)
  endtask
endclass
EOF

if ! grep -q 'kmac_fifo_empty_status_vseq' "${VSEQ_LIST}"; then
  printf '\n`include "kmac_fifo_empty_status_vseq.sv"\n' >> "${VSEQ_LIST}"
fi

if ! grep -q 'seq_lib/kmac_fifo_empty_status_vseq.sv' "${ENV_CORE}"; then
  sed -i '/seq_lib\/kmac_stress_all_vseq\.sv/a\      - seq_lib\/kmac_fifo_empty_status_vseq.sv: {is_include_file: true}' "${ENV_CORE}"
fi

python ./util/dvsim/dvsim.py ./hw/ip/kmac/dv/kmac_unmasked_sim_cfg.hjson \
  -i kmac_smoke \
  -t vcs \
  --local \
  --max-parallel 1 \
  --build-unique \
  --build-seed 1 \
  --fixed-seed 1 \
  --no-rerun \
  --build-timeout-mins 20 \
  --run-timeout-mins 20 \
  --scratch-root "${TB_ROOT}/scratch" \
  --run-opts "+UVM_TEST_SEQ=kmac_fifo_empty_status_vseq" \
  --print-interval 30 \
  2>&1 | tee "${LOG}"
rc=${PIPESTATUS[0]}

if [ "${rc}" -eq 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TB_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TB_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
fi

exit "${rc}"
