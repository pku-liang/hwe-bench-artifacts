#!/bin/bash
cd /home/opentitan || exit 1
set +e

# Use a fixed seed that reproduces the base failure and passes with the fix.
timeout -k 60 1800 python util/dvsim/dvsim.py hw/ip/keymgr/dv/keymgr_sim_cfg.hjson \
  -i keymgr_kmac_rsp_err \
  -t vcs \
  --local \
  --max-parallel 1 \
  --fixed-seed 1 \
  --reseed 1 \
  --scratch-root /home/opentitan/.tb_keymgr_kmac_rsp_err_case \
  --proj-root /home/opentitan \
  --branch mswebench \
  --purge
rc=$?

if [ "$rc" -eq 0 ]; then
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: keymgr_kmac_rsp_err_seed1 ... PASS"
  echo "HWE_BENCH_RESULTS_END"
else
  echo "HWE_BENCH_RESULTS_START"
  echo "TEST: keymgr_kmac_rsp_err_seed1 ... FAIL"
  echo "HWE_BENCH_RESULTS_END"
fi

exit "$rc"
