#!/bin/bash
set -u

cd /home/cva6 || exit 1

if [ -f /etc/cva6_tools_path.sh ]; then
  # shellcheck disable=SC1091
  source /etc/cva6_tools_path.sh
fi

export VERILATOR_INSTALL_DIR=/tools/verilator-v5.008
export VERILATOR_ROOT="${VERILATOR_INSTALL_DIR}/share/verilator"
export VERILATOR_BIN="${VERILATOR_INSTALL_DIR}/bin/verilator_bin"
export PATH="${VERILATOR_INSTALL_DIR}/bin:${VERILATOR_ROOT}/bin:${PATH}"
export C_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${C_INCLUDE_PATH:+:${C_INCLUDE_PATH}}"
export CPLUS_INCLUDE_PATH="${VERILATOR_ROOT}/include:${VERILATOR_ROOT}/include/vltstd${CPLUS_INCLUDE_PATH:+:${CPLUS_INCLUDE_PATH}}"

TB_DIR=/home/cva6/.tb_decoder_illegal_bext
OBJ_DIR="${TB_DIR}/obj_dir"
BUILD_LOG="${TB_DIR}/build.log"
RUN_LOG="${TB_DIR}/run.log"

rm -rf "${TB_DIR}"
mkdir -p "${TB_DIR}"

cat > "${TB_DIR}/cva6_config_pkg.sv" <<'SVEOF'
package cva6_config_pkg;

  localparam CVA6ConfigXlen = 32;

  localparam CVA6ConfigRVF = 0;
  localparam CVA6ConfigF16En = 0;
  localparam CVA6ConfigF16AltEn = 0;
  localparam CVA6ConfigF8En = 0;
  localparam CVA6ConfigFVecEn = 0;

  localparam CVA6ConfigCvxifEn = 0;
  localparam CVA6ConfigCExtEn = 1;
  localparam CVA6ConfigZcbExtEn = 0;
  localparam CVA6ConfigZcmpExtEn = 0;
  localparam CVA6ConfigAExtEn = 1;
  localparam CVA6ConfigHExtEn = 0;
  localparam CVA6ConfigBExtEn = 1;
  localparam CVA6ConfigVExtEn = 0;
  localparam CVA6ConfigRVZiCond = 0;

  localparam CVA6ConfigAxiIdWidth = 4;
  localparam CVA6ConfigAxiAddrWidth = 64;
  localparam CVA6ConfigAxiDataWidth = 64;
  localparam CVA6ConfigFetchUserEn = 0;
  localparam CVA6ConfigFetchUserWidth = CVA6ConfigXlen;
  localparam CVA6ConfigDataUserEn = 0;
  localparam CVA6ConfigDataUserWidth = CVA6ConfigXlen;

  localparam CVA6ConfigIcacheByteSize = 16384;
  localparam CVA6ConfigIcacheSetAssoc = 4;
  localparam CVA6ConfigIcacheLineWidth = 128;
  localparam CVA6ConfigDcacheByteSize = 32768;
  localparam CVA6ConfigDcacheSetAssoc = 8;
  localparam CVA6ConfigDcacheLineWidth = 128;

  localparam CVA6ConfigDcacheIdWidth = 1;
  localparam CVA6ConfigMemTidWidth = 2;

  localparam CVA6ConfigWtDcacheWbufDepth = 8;

  localparam CVA6ConfigSuperscalarEn = 0;
  localparam CVA6ConfigNrCommitPorts = 2;
  localparam CVA6ConfigNrScoreboardEntries = 8;

  localparam CVA6ConfigFpgaEn = 0;

  localparam CVA6ConfigNrLoadPipeRegs = 1;
  localparam CVA6ConfigNrStorePipeRegs = 0;
  localparam CVA6ConfigNrLoadBufEntries = 2;

  localparam CVA6ConfigRASDepth = 2;
  localparam CVA6ConfigBTBEntries = 32;
  localparam CVA6ConfigBHTEntries = 128;

  localparam CVA6ConfigTvalEn = 1;

  localparam CVA6ConfigNrPMPEntries = 8;

  localparam CVA6ConfigPerfCounterEn = 1;

  localparam config_pkg::cache_type_t CVA6ConfigDcacheType = config_pkg::WT;

  localparam CVA6ConfigMmuPresent = 1;

  localparam CVA6ConfigRvfiTrace = 1;

  localparam config_pkg::cva6_user_cfg_t cva6_cfg = '{
      XLEN: unsigned'(CVA6ConfigXlen),
      FpgaEn: bit'(CVA6ConfigFpgaEn),
      TechnoCut: bit'(0),
      NrCommitPorts: unsigned'(CVA6ConfigNrCommitPorts),
      AxiAddrWidth: unsigned'(CVA6ConfigAxiAddrWidth),
      AxiDataWidth: unsigned'(CVA6ConfigAxiDataWidth),
      AxiIdWidth: unsigned'(CVA6ConfigAxiIdWidth),
      AxiUserWidth: unsigned'(CVA6ConfigDataUserWidth),
      MemTidWidth: unsigned'(CVA6ConfigMemTidWidth),
      NrLoadBufEntries: unsigned'(CVA6ConfigNrLoadBufEntries),
      RVF: bit'(CVA6ConfigRVF),
      RVD: bit'(CVA6ConfigRVF),
      XF16: bit'(CVA6ConfigF16En),
      XF16ALT: bit'(CVA6ConfigF16AltEn),
      XF8: bit'(CVA6ConfigF8En),
      RVA: bit'(CVA6ConfigAExtEn),
      RVB: bit'(CVA6ConfigBExtEn),
      RVV: bit'(CVA6ConfigVExtEn),
      RVC: bit'(CVA6ConfigCExtEn),
      RVH: bit'(CVA6ConfigHExtEn),
      RVZCB: bit'(CVA6ConfigZcbExtEn),
      RVZCMP: bit'(CVA6ConfigZcmpExtEn),
      XFVec: bit'(CVA6ConfigFVecEn),
      CvxifEn: bit'(CVA6ConfigCvxifEn),
      RVZiCond: bit'(CVA6ConfigRVZiCond),
      RVZicntr: bit'(1),
      RVZihpm: bit'(1),
      NrScoreboardEntries: unsigned'(CVA6ConfigNrScoreboardEntries),
      PerfCounterEn: bit'(CVA6ConfigPerfCounterEn),
      MmuPresent: bit'(CVA6ConfigMmuPresent),
      RVS: bit'(1),
      RVU: bit'(1),
      HaltAddress: 64'h800,
      ExceptionAddress: 64'h808,
      RASDepth: unsigned'(CVA6ConfigRASDepth),
      BTBEntries: unsigned'(CVA6ConfigBTBEntries),
      BHTEntries: unsigned'(CVA6ConfigBHTEntries),
      DmBaseAddress: 64'h0,
      TvalEn: bit'(CVA6ConfigTvalEn),
      DirectVecOnly: bit'(0),
      NrPMPEntries: unsigned'(CVA6ConfigNrPMPEntries),
      PMPCfgRstVal: {16{64'h0}},
      PMPAddrRstVal: {16{64'h0}},
      PMPEntryReadOnly: 16'd0,
      NOCType: config_pkg::NOC_TYPE_AXI4_ATOP,
      NrNonIdempotentRules: unsigned'(2),
      NonIdempotentAddrBase: 1024'({64'b0, 64'b0}),
      NonIdempotentLength: 1024'({64'b0, 64'b0}),
      NrExecuteRegionRules: unsigned'(3),
      ExecuteRegionAddrBase: 1024'({64'h8000_0000, 64'h1_0000, 64'h0}),
      ExecuteRegionLength: 1024'({64'h40000000, 64'h10000, 64'h1000}),
      NrCachedRegionRules: unsigned'(1),
      CachedRegionAddrBase: 1024'({64'h8000_0000}),
      CachedRegionLength: 1024'({64'h40000000}),
      MaxOutstandingStores: unsigned'(7),
      DebugEn: bit'(1),
      AxiBurstWriteEn: bit'(0),
      IcacheByteSize: unsigned'(CVA6ConfigIcacheByteSize),
      IcacheSetAssoc: unsigned'(CVA6ConfigIcacheSetAssoc),
      IcacheLineWidth: unsigned'(CVA6ConfigIcacheLineWidth),
      DCacheType: CVA6ConfigDcacheType,
      DcacheByteSize: unsigned'(CVA6ConfigDcacheByteSize),
      DcacheSetAssoc: unsigned'(CVA6ConfigDcacheSetAssoc),
      DcacheLineWidth: unsigned'(CVA6ConfigDcacheLineWidth),
      DataUserEn: unsigned'(CVA6ConfigDataUserEn),
      WtDcacheWbufDepth: int'(CVA6ConfigWtDcacheWbufDepth),
      FetchUserWidth: unsigned'(CVA6ConfigFetchUserWidth),
      FetchUserEn: unsigned'(CVA6ConfigFetchUserEn),
      InstrTlbEntries: int'(2),
      DataTlbEntries: int'(2),
      UseSharedTlb: bit'(1),
      SharedTlbDepth: int'(64),
      NrLoadPipeRegs: int'(CVA6ConfigNrLoadPipeRegs),
      NrStorePipeRegs: int'(CVA6ConfigNrStorePipeRegs),
      DcacheIdWidth: int'(CVA6ConfigDcacheIdWidth)
  };

endpackage
SVEOF

cat > "${TB_DIR}/decoder_illegal_tb.sv" <<'SVEOF'
module decoder_illegal_tb (
    input  logic [31:0] instruction_i,
    output logic        exception_valid_o,
    output logic [31:0] exception_cause_o,
    output logic [31:0] exception_tval_o
);
  localparam config_pkg::cva6_cfg_t CVA6Cfg = build_config_pkg::build_config(
      cva6_config_pkg::cva6_cfg
  );

  localparam type branchpredict_sbe_t = struct packed {
    ariane_pkg::cf_t         cf;
    logic [CVA6Cfg.VLEN-1:0] predict_address;
  };

  localparam type exception_t = struct packed {
    logic [CVA6Cfg.XLEN-1:0]  cause;
    logic [CVA6Cfg.XLEN-1:0]  tval;
    logic [CVA6Cfg.GPLEN-1:0] tval2;
    logic [31:0]              tinst;
    logic                     gva;
    logic                     valid;
  };

  localparam type irq_ctrl_t = struct packed {
    logic [CVA6Cfg.XLEN-1:0] mie;
    logic [CVA6Cfg.XLEN-1:0] mip;
    logic [CVA6Cfg.XLEN-1:0] mideleg;
    logic [CVA6Cfg.XLEN-1:0] hideleg;
    logic                    sie;
    logic                    global_enable;
  };

  localparam type scoreboard_entry_t = struct packed {
    logic [CVA6Cfg.VLEN-1:0]             pc;
    logic [CVA6Cfg.TRANS_ID_BITS-1:0]    trans_id;
    ariane_pkg::fu_t                     fu;
    ariane_pkg::fu_op                    op;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rs1;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rs2;
    logic [ariane_pkg::REG_ADDR_SIZE-1:0] rd;
    logic [CVA6Cfg.XLEN-1:0]             result;
    logic                                valid;
    logic                                use_imm;
    logic                                use_zimm;
    logic                                use_pc;
    exception_t                          ex;
    branchpredict_sbe_t                  bp;
    logic                                is_compressed;
    logic                                is_macro_instr;
    logic                                is_last_macro_instr;
    logic                                is_double_rd_macro_instr;
    logic                                vfp;
  };

  localparam type interrupts_t = struct packed {
    logic [CVA6Cfg.XLEN-1:0] S_SW;
    logic [CVA6Cfg.XLEN-1:0] VS_SW;
    logic [CVA6Cfg.XLEN-1:0] M_SW;
    logic [CVA6Cfg.XLEN-1:0] S_TIMER;
    logic [CVA6Cfg.XLEN-1:0] VS_TIMER;
    logic [CVA6Cfg.XLEN-1:0] M_TIMER;
    logic [CVA6Cfg.XLEN-1:0] S_EXT;
    logic [CVA6Cfg.XLEN-1:0] VS_EXT;
    logic [CVA6Cfg.XLEN-1:0] M_EXT;
    logic [CVA6Cfg.XLEN-1:0] HS_EXT;
  };

  localparam interrupts_t INTERRUPTS = '{
      S_SW: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_S_SOFT),
      VS_SW: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_VS_SOFT),
      M_SW: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_M_SOFT),
      S_TIMER: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_S_TIMER),
      VS_TIMER: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_VS_TIMER),
      M_TIMER: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_M_TIMER),
      S_EXT: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_S_EXT),
      VS_EXT: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_VS_EXT),
      M_EXT: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_M_EXT),
      HS_EXT: (1 << (CVA6Cfg.XLEN - 1)) | CVA6Cfg.XLEN'(riscv::IRQ_HS_EXT)
  };

  scoreboard_entry_t instruction_o;
  logic [31:0] orig_instr_o;
  logic is_control_flow_instr_o;

  decoder #(
      .CVA6Cfg(CVA6Cfg),
      .branchpredict_sbe_t(branchpredict_sbe_t),
      .exception_t(exception_t),
      .irq_ctrl_t(irq_ctrl_t),
      .scoreboard_entry_t(scoreboard_entry_t),
      .interrupts_t(interrupts_t),
      .INTERRUPTS(INTERRUPTS)
  ) dut (
      .debug_req_i(1'b0),
      .pc_i('0),
      .is_compressed_i(1'b0),
      .compressed_instr_i('0),
      .is_illegal_i(1'b0),
      .instruction_i(instruction_i),
      .is_macro_instr_i(1'b0),
      .is_last_macro_instr_i(1'b0),
      .is_double_rd_macro_instr_i(1'b0),
      .branch_predict_i('0),
      .ex_i('0),
      .irq_i('0),
      .irq_ctrl_i('0),
      .priv_lvl_i(riscv::PRIV_LVL_M),
      .v_i(1'b0),
      .debug_mode_i(1'b0),
      .fs_i(riscv::Off),
      .vfs_i(riscv::Off),
      .frm_i('0),
      .vs_i(riscv::Off),
      .tvm_i(1'b0),
      .tw_i(1'b0),
      .vtw_i(1'b0),
      .tsr_i(1'b0),
      .hu_i(1'b0),
      .instruction_o(instruction_o),
      .orig_instr_o(orig_instr_o),
      .is_control_flow_instr_o(is_control_flow_instr_o)
  );

  assign exception_valid_o = instruction_o.ex.valid;
  assign exception_cause_o = instruction_o.ex.cause;
  assign exception_tval_o = instruction_o.ex.tval;
endmodule
SVEOF

cat > "${TB_DIR}/decoder_illegal_tb.cpp" <<'CPPEOF'
#include <cstdint>
#include <iostream>

#include "Vdecoder_illegal_tb.h"
#include "verilated.h"

struct DecodeCase {
  const char* name;
  uint32_t instruction;
  bool expect_exception;
  uint32_t expect_cause;
};

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);

  Vdecoder_illegal_tb top;

  const DecodeCase cases[] = {
      {"valid_ctz", 0x60101013u, false, 0u},
      {"invalid_ctz_reserved_bits", 0x60901013u, true, 2u},
  };

  bool all_ok = true;
  for (const auto& test_case : cases) {
    top.instruction_i = test_case.instruction;
    top.eval();

    const bool got_exception = top.exception_valid_o != 0;
    bool ok = got_exception == test_case.expect_exception;
    if (test_case.expect_exception) {
      ok = ok && (top.exception_cause_o == test_case.expect_cause) &&
           (top.exception_tval_o == test_case.instruction);
    } else {
      ok = ok && (top.exception_cause_o == 0u);
    }

    std::cout << test_case.name << ": instr=0x" << std::hex << test_case.instruction
              << " exception=" << std::dec << static_cast<int>(got_exception)
              << " cause=" << top.exception_cause_o
              << " tval=0x" << std::hex << top.exception_tval_o << std::dec
              << (ok ? " OK" : " BAD") << std::endl;
    all_ok = all_ok && ok;
  }

  top.final();
  return all_ok ? 0 : 1;
}
CPPEOF

set +e
"${VERILATOR_BIN}" -sv --cc --exe \
  --top-module decoder_illegal_tb \
  --Mdir "${OBJ_DIR}" \
  -Wno-fatal \
  -I"${TB_DIR}" \
  -I/home/cva6/core/include \
  /home/cva6/core/include/config_pkg.sv \
  "${TB_DIR}/cva6_config_pkg.sv" \
  /home/cva6/core/include/riscv_pkg.sv \
  /home/cva6/core/include/ariane_pkg.sv \
  /home/cva6/core/include/build_config_pkg.sv \
  /home/cva6/core/cva6_accel_first_pass_decoder_stub.sv \
  /home/cva6/core/decoder.sv \
  "${TB_DIR}/decoder_illegal_tb.sv" \
  "${TB_DIR}/decoder_illegal_tb.cpp" \
  > "${BUILD_LOG}" 2>&1
build_rc=$?
if [ "${build_rc}" -eq 0 ]; then
  make -C "${OBJ_DIR}" -f Vdecoder_illegal_tb.mk -j "${NUM_JOBS:-4}" \
    VERILATOR_ROOT="${VERILATOR_ROOT}" \
    >> "${BUILD_LOG}" 2>&1
  build_rc=$?
fi

run_rc=1
if [ "${build_rc}" -eq 0 ]; then
  "${OBJ_DIR}/Vdecoder_illegal_tb" > "${RUN_LOG}" 2>&1
  run_rc=$?
fi
set -e

rc=$run_rc
if [ "${build_rc}" -ne 0 ]; then
  rc=$build_rc
fi

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: decoder_illegal_bext_reserved_bits ... PASS"
else
  echo "TEST: decoder_illegal_bext_reserved_bits ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

if [ -f "${BUILD_LOG}" ]; then
  cat "${BUILD_LOG}"
fi
if [ -f "${RUN_LOG}" ]; then
  cat "${RUN_LOG}"
fi

exit "${rc}"
