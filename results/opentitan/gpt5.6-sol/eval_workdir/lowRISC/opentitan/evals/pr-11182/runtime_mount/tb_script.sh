#!/bin/bash
cd /home/opentitan
set +e

TB_NAME="chip_sw_uart_tx_rx_alt_clk_freq_low_speed"
SCRATCH_ROOT="/home/opentitan/.tb_chip_uart_extclk_low_speed"
RUN_LOG="/home/opentitan/.tb_chip_uart_extclk_low_speed/dvsim.log"

mkdir -p "$SCRATCH_ROOT"

./util/dvsim/dvsim.py hw/top_earlgrey/dv/chip_sim_cfg.hjson \
  -i chip_sw_uart_tx_rx_alt_clk_freq_low_speed \
  -t vcs \
  --fixed-seed 1 \
  --reseed 1 \
  --scratch-root "$SCRATCH_ROOT" \
  >"$RUN_LOG" 2>&1
rc=$?

if [ $rc -eq 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TB_NAME} ... PASS"
  echo "HWE_BENCH_RESULTS_END"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: ${TB_NAME} ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
fi

tail -n 200 "$RUN_LOG" 2>/dev/null
exit $rc
