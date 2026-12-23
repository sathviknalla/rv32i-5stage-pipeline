#ifndef _RVMODEL_MACROS_H
#define _RVMODEL_MACROS_H

#define RVMODEL_DATA_SECTION \
  .pushsection .tohost,"aw",@progbits; \
  .align 8; .global tohost; tohost: .dword 0; \
  .align 8; .global fromhost; fromhost: .dword 0; \
  .popsection

// Core has no CSRs/Zicsr: override boot sequence to empty (no csrw instructions).
#define RVMODEL_BOOT_TO_MMODE \
  rvtest_boot_to_mmode:

// MMIO halt & console addresses for rv32i_core testbench
#define RVMODEL_HALT_ADDR    0x90000000
#define RVMODEL_CONSOLE_ADDR 0x90000004

#define RVMODEL_HALT_PASS \
  li t0, RVMODEL_HALT_ADDR; \
  li t1, 1; \
  sw t1, 0(t0); \
  1: j 1b;

#define RVMODEL_HALT_FAIL \
  li t0, RVMODEL_HALT_ADDR; \
  li t1, 2; \
  sw t1, 0(t0); \
  1: j 1b;

#define RVMODEL_IO_WRITE_STR(_R1, _R2, _R3, _STR_PTR) \
1:                           ; \
  lbu  _R1, 0(_STR_PTR)      ; \
  beqz _R1, 3f               ; \
2:                           ; \
  li   _R2, RVMODEL_CONSOLE_ADDR ; \
  sb   _R1, 0(_R2)           ; \
  addi _STR_PTR, _STR_PTR, 1 ; \
  j 1b                       ; \
3:

#endif // _RVMODEL_MACROS_H
