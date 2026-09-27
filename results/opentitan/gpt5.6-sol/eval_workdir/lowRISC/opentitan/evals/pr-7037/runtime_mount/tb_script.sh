#!/bin/bash
cd /home/opentitan
set -uo pipefail

if [ -f /etc/opentitan_bash_env ]; then
  source /etc/opentitan_bash_env
fi

TEST_NAME="tlul_cmd_intg_gen_data_intg_masking"
TB_DIR="/home/opentitan/.tb_tlul_cmd_intg_gen"
COMPILE_LOG="$TB_DIR/compile.log"
RUN_LOG="$TB_DIR/run.log"
SIMV="$TB_DIR/simv"

rm -rf "$TB_DIR"
mkdir -p "$TB_DIR"

cat > "$TB_DIR/tb.sv" <<'SV'
module tb;
  import top_pkg::*;
  import tlul_pkg::*;

  tl_h2d_t tl_i;
  tl_h2d_t tl_o;

  tlul_cmd_intg_gen dut (
    .tl_i(tl_i),
    .tl_o(tl_o)
  );

  task automatic run_case(string name,
                          logic [TL_DW-1:0] data,
                          logic [TL_DBW-1:0] mask,
                          logic [TL_AW-1:0] addr);
    logic [TL_DW-1:0] exp_data;
    logic [DataIntgWidth-1:0] exp_data_intg;
    logic [H2DCmdIntgWidth-1:0] exp_cmd_intg;

    tl_i = TL_H2D_DEFAULT;
    tl_i.a_valid = 1'b1;
    tl_i.a_opcode = (&mask) ? PutFullData : PutPartialData;
    tl_i.a_size = TL_SZW'(2);
    tl_i.a_source = '0;
    tl_i.a_address = addr;
    tl_i.a_mask = mask;
    tl_i.a_data = data;
    tl_i.a_user = TL_A_USER_DEFAULT;
    tl_i.a_user.tl_type = DataType;
    #1;

    exp_data = '0;
    for (int i = 0; i < TL_DBW; i++) begin
      exp_data[i*8 +: 8] = mask[i] ? data[i*8 +: 8] : '0;
    end
    exp_data_intg = get_data_intg(exp_data);
    exp_cmd_intg = get_cmd_intg(tl_i);

    if (tl_o.a_data !== exp_data) begin
      $display("RUNTIME_FAIL %s data expected=%08x actual=%08x",
               name, exp_data, tl_o.a_data);
      $fatal(1);
    end
    if (tl_o.a_user.data_intg !== exp_data_intg) begin
      $display("RUNTIME_FAIL %s data_intg expected=%0x actual=%0x",
               name, exp_data_intg, tl_o.a_user.data_intg);
      $fatal(1);
    end
    if (tl_o.a_user.cmd_intg !== exp_cmd_intg) begin
      $display("RUNTIME_FAIL %s cmd_intg expected=%0x actual=%0x",
               name, exp_cmd_intg, tl_o.a_user.cmd_intg);
      $fatal(1);
    end

    $display("RUNTIME_PASS %s", name);
  endtask

  initial begin
    run_case("partial_write", 32'hDEADBEEF, 4'b0101, 32'h00000104);
    run_case("full_write", 32'h12345678, 4'b1111, 32'h00000208);
    $display("RUNTIME_PASS all_cases");
    $finish;
  end
endmodule
SV

rc=1

set +e
vcs -full64 -sverilog \
  +incdir+/home/opentitan/hw/ip/prim/rtl \
  -timescale=1ns/1ps \
  -l "$COMPILE_LOG" \
  -o "$SIMV" \
  /home/opentitan/hw/top_earlgrey/rtl/top_pkg.sv \
  /home/opentitan/hw/ip/prim/rtl/prim_secded_pkg.sv \
  /home/opentitan/hw/ip/prim/rtl/prim_secded_39_32_enc.sv \
  /home/opentitan/hw/ip/prim/rtl/prim_secded_64_57_enc.sv \
  /home/opentitan/hw/ip/tlul/rtl/tlul_pkg.sv \
  /home/opentitan/hw/ip/tlul/rtl/tlul_cmd_intg_gen.sv \
  "$TB_DIR/tb.sv"
compile_rc=$?

if [ "$compile_rc" -eq 0 ]; then
  "$SIMV" | tee "$RUN_LOG"
  sim_rc=${PIPESTATUS[0]}
  # VCS can still exit 0 after $fatal, so require the terminal pass marker as well.
  if [ "$sim_rc" -eq 0 ] && grep -q "RUNTIME_PASS all_cases" "$RUN_LOG"; then
    rc=0
  fi
fi
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "$rc" -eq 0 ]; then
  echo "TEST: $TEST_NAME ... PASS"
else
  echo "TEST: $TEST_NAME ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "$rc"
