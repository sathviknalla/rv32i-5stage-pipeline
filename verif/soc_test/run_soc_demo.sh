#!/usr/bin/env bash
# Reproducible runner for the rv32i_soc 1,000-matrix demo and AXI CoreMark.
# Usage: bash verif/soc_test/run_soc_demo.sh [bex]
set -euo pipefail

BEX="${1:-0}"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
CM_DIR="$HOME/tools/coremark"
TMP=$(mktemp -d /tmp/soc_demo_XXXXXX)
trap 'rm -rf "$TMP"' EXIT

VER_MAJOR=$(verilator --version | awk '{print $2}' | cut -d. -f1)
VCFLAGS=()
if [ "${VER_MAJOR:-0}" -ge 5 ]; then
    VCFLAGS=(-CFLAGS -DVERILATOR_V5)
fi

verilator --cc --exe --build -j 4 \
    -Wno-WIDTH -Wno-UNUSED -Wno-UNOPTFLAT -Wno-CASEINCOMPLETE -Wno-BLKSEQ -Wno-UNSIGNED \
    --public-flat-rw -GBRANCH_IN_EX="$BEX" ${VCFLAGS[@]+"${VCFLAGS[@]}"} --top-module rv32i_soc -Mdir "$TMP/obj_soc" \
    "$REPO/rv32i_core.v" "$REPO/rtl/rv32i_core_bus.v" \
    "$REPO/rtl/soc/axi_lite_imem_master.v" "$REPO/rtl/soc/axi_lite_dmem_master.v" \
    "$REPO/rtl/soc/bram_64k.v" \
    "$REPO/rtl/vendor/systolic_array/pe_cell.v" "$REPO/rtl/vendor/systolic_array/shiftbuf.v" \
    "$REPO/rtl/vendor/systolic_array/requant_unit.v" "$REPO/rtl/vendor/systolic_array/skip_counter.v" \
    "$REPO/rtl/vendor/systolic_array/cycle_ctrl.v" "$REPO/rtl/vendor/systolic_array/systolic_array.v" \
    "$REPO/rtl/soc/axi_systolic_wrapper.v" "$REPO/rtl/soc/rv32i_soc.v" \
    "$REPO/verif/soc_test/sim_soc_p5.cpp"

riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -O2 -ffreestanding -nostdlib -static \
    -T "$REPO/sw/soc_demo/link.ld" -o "$TMP/demo.elf" \
    "$REPO/sw/soc_demo/start.S" "$REPO/sw/soc_demo/demo.c" -lgcc
riscv64-unknown-elf-objcopy -O binary "$TMP/demo.elf" "$TMP/demo.bin"
TH=$(riscv64-unknown-elf-nm "$TMP/demo.elf" | awk '$3=="tohost"{print $1}')
echo "=== rv32i_soc 1,000-matrix demo (BRANCH_IN_EX=$BEX) ==="
"$TMP/obj_soc/Vrv32i_soc" "$TMP/demo.bin" "$TH" 100000000

if [ -d "$CM_DIR" ]; then
    riscv64-unknown-elf-gcc -march=rv32i -mabi=ilp32 -O2 -ffreestanding -nostdlib -static \
        -Dprintf=ee_printf -I"$REPO/sw/coremark" -I"$CM_DIR" \
        -DITERATIONS=1 -DCOREMARK_SEED1=0x0 -DCOREMARK_SEED2=0x0 -DCOREMARK_SEED3=0x66 \
        -T "$REPO/sw/coremark/link.ld" -o "$TMP/cm.elf" \
        "$REPO/sw/coremark/start.S" "$REPO/sw/coremark/core_portme.c" \
        "$CM_DIR/core_list_join.c" "$CM_DIR/core_main.c" "$CM_DIR/core_matrix.c" "$CM_DIR/core_state.c" "$CM_DIR/core_util.c" \
        -lgcc
    riscv64-unknown-elf-objcopy -O binary "$TMP/cm.elf" "$TMP/cm.bin"
    CTH=$(riscv64-unknown-elf-nm "$TMP/cm.elf" | awk '$3=="tohost"{print $1}')
    echo "=== rv32i_soc AXI CoreMark (BRANCH_IN_EX=$BEX, 0,0,0x66, sim NOT reportable) ==="
    "$TMP/obj_soc/Vrv32i_soc" "$TMP/cm.bin" "$CTH" 100000000
fi
