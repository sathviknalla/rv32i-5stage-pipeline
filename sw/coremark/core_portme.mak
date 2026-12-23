# CoreMark bare-metal RV32I Makefile fragment for rv32i_core_bus
CC      = riscv64-unknown-elf-gcc
OBJCOPY = riscv64-unknown-elf-objcopy
PORT_DIR = $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
PORT_CFLAGS = -march=rv32i -mabi=ilp32 -O2 -ffreestanding -nostdlib -static -Dprintf=ee_printf -I$(PORT_DIR)
LFLAGS_END += -T$(PORT_DIR)/link.ld -lgcc
PORT_SRCS = $(PORT_DIR)/start.S $(PORT_DIR)/core_portme.c
ITERATIONS = 1
LOAD = echo "Load via Verilator sim_bus_main"
RUN  = echo "Run via python3 sw/coremark/build_and_run.py"
