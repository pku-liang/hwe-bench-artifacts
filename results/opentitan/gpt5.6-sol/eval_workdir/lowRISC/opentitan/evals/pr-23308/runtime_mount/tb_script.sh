#!/bin/bash
set -uo pipefail

cd /home/opentitan || exit 1

export PATH="/tools/riscv/bin:${PATH}"

TEST_NAME="manifest_address_translation"
TB_DIR="/home/opentitan/.tb_manifest_address_translation"

set +e
(
  set -euo pipefail

  rm -rf "${TB_DIR}"
  mkdir -p "${TB_DIR}"

  cat > "${TB_DIR}/min_boot.S" <<'ASM'
.section .vectors,"ax"
.globl _start_vec
_start_vec:
  j _rom_ext_start_boot

.section .crt,"ax"
.globl _crt_init
_crt_init:
  nop

.section .text,"ax"
.globl _rom_ext_start_boot
_rom_ext_start_boot:
  nop
  ret

.section .shutdown,"ax"
.globl _shutdown_stub
_shutdown_stub:
  nop

.section .static_critical.version,"aw",@nobits
.globl _static_critical_pad
_static_critical_pad:
  .space 8136
ASM

  python - <<'PY'
from pathlib import Path

tb_dir = Path("/home/opentitan/.tb_manifest_address_translation")
src = Path("/home/opentitan/sw/device/silicon_creator/lib/manifest_def.c").read_text(
    encoding="utf-8"
).splitlines()

addr_idx = None
manifest_version_idx = None
for idx, line in enumerate(src):
    if ".address_translation" in line:
        addr_idx = idx
    if ".manifest_version" in line:
        manifest_version_idx = idx

# GCC 10 accepts the repo source as C, but this minimal build uses C++ mode to
# sidestep older `_Generic` issues in hardened.h. C++20 requires designated
# initializers to appear in declaration order, so reorder this one field if it
# is present.
if (
    addr_idx is not None
    and manifest_version_idx is not None
    and addr_idx > manifest_version_idx
):
    line = src.pop(addr_idx)
    src.insert(manifest_version_idx, line)

(tb_dir / "manifest_def_build.cc").write_text("\n".join(src) + "\n", encoding="utf-8")
PY

  riscv32-unknown-elf-gcc \
    -c \
    -I/home/opentitan \
    -Os \
    -ffreestanding \
    -march=rv32imc \
    -mabi=ilp32 \
    "${TB_DIR}/min_boot.S" \
    -o "${TB_DIR}/min_boot.o"

  riscv32-unknown-elf-g++ \
    -x c++ \
    -std=gnu++20 \
    -c \
    -I/home/opentitan \
    -Os \
    -ffreestanding \
    -march=rv32imc \
    -mabi=ilp32 \
    "${TB_DIR}/manifest_def_build.cc" \
    -o "${TB_DIR}/manifest_def.o"

  riscv32-unknown-elf-gcc \
    -nostdlib \
    -nostartfiles \
    -T /home/opentitan/sw/device/silicon_creator/rom_ext/rom_ext_slot_a.ld \
    "${TB_DIR}/min_boot.o" \
    "${TB_DIR}/manifest_def.o" \
    -o "${TB_DIR}/slot_a.elf"

  riscv32-unknown-elf-gcc \
    -nostdlib \
    -nostartfiles \
    -T /home/opentitan/sw/device/silicon_creator/rom_ext/rom_ext_slot_virtual.ld \
    "${TB_DIR}/min_boot.o" \
    "${TB_DIR}/manifest_def.o" \
    -o "${TB_DIR}/slot_virtual.elf"

  riscv32-unknown-elf-objcopy -O binary "${TB_DIR}/slot_a.elf" "${TB_DIR}/slot_a.bin"
  riscv32-unknown-elf-objcopy -O binary "${TB_DIR}/slot_virtual.elf" "${TB_DIR}/slot_virtual.bin"

  cat > "${TB_DIR}/tb.sv" <<'SV'
module tb;
  localparam int OFFSET = 816;
  localparam int WORD_BYTES = 4;
  localparam int MIN_BYTES = OFFSET + WORD_BYTES;
  localparam int unsigned HARDENED_FALSE = 32'h0000_01d4;
  localparam int unsigned HARDENED_TRUE  = 32'h0000_0739;

  byte unsigned slot_a_data [0:2047];
  byte unsigned slot_virtual_data [0:2047];

  function automatic int unsigned read_word(input byte unsigned data [0:2047]);
    return {data[OFFSET + 3], data[OFFSET + 2], data[OFFSET + 1], data[OFFSET]};
  endfunction

  task automatic check_image(
      input string path,
      inout byte unsigned data [0:2047],
      input int unsigned expected
  );
    integer fd;
    integer bytes_read;
    int unsigned actual;
    begin
      fd = $fopen(path, "rb");
      if (fd == 0) begin
        $fatal(1, "failed to open %0s", path);
      end

      bytes_read = $fread(data, fd);
      $fclose(fd);
      if (bytes_read < MIN_BYTES) begin
        $fatal(1, "%0s too short: %0d bytes", path, bytes_read);
      end

      actual = read_word(data);
      if (actual !== expected) begin
        $fatal(1, "%0s offset %0d expected 0x%08x got 0x%08x",
               path, OFFSET, expected, actual);
      end
    end
  endtask

  initial begin
    check_image("/home/opentitan/.tb_manifest_address_translation/slot_a.bin",
                slot_a_data, HARDENED_FALSE);
    check_image("/home/opentitan/.tb_manifest_address_translation/slot_virtual.bin",
                slot_virtual_data, HARDENED_TRUE);
    $display("manifest address translation values are correct");
    $finish;
  end
endmodule
SV

  vcs -full64 -sverilog "${TB_DIR}/tb.sv" -o "${TB_DIR}/simv" -l "${TB_DIR}/vcs_compile.log"
  "${TB_DIR}/simv" | tee "${TB_DIR}/vcs_run.log"

  # On this VCS image, `$fatal` is printed to the transcript but the process
  # still exits zero. Use the runtime log as the tie-breaker only for this
  # simulator quirk.
  if grep -q '^Fatal:' "${TB_DIR}/vcs_run.log"; then
    exit 1
  fi
  grep -q 'manifest address translation values are correct' "${TB_DIR}/vcs_run.log"
)
rc=$?
set -e

echo "HWE_BENCH_RESULTS_START"
if [ "${rc}" -eq 0 ]; then
  echo "TEST: ${TEST_NAME} ... PASS"
else
  echo "TEST: ${TEST_NAME} ... FAIL"
fi
echo "HWE_BENCH_RESULTS_END"

exit "${rc}"
