#ifndef _RISCV_ARCH_TEST_NOCSR_H
#define _RISCV_ARCH_TEST_NOCSR_H

/*
 * Zero-CSR ACT4 execution header for rv32i_core (RV32I unprivileged only,
 * no Zicsr, no FENCE, no ECALL/EBREAK). Executes 100% of each official
 * riscv-arch-test tests/rv32i/I/I-*.S file verbatim and records every
 * RVTEST_SIGUPD word into [signature_base, signature_end) for exact
 * word-by-word comparison against Spike.
 */

#ifndef SIGUPD_COUNT
#define SIGUPD_COUNT 1024
#endif

#define SIG_STRIDE 4
#define REGWIDTH 4
#define LI(_rd, _val) li _rd, _val
#define LA(_rd, _sym) la _rd, _sym
#define LREG lw
#define SREG sw

#define RVTEST_BEGIN \
  .section .text.init ;\
  .globl rvtest_entry_point ;\
  .globl _start ;\
  rvtest_entry_point: ;\
  _start: ;\
    la x2, signature_base ;\
    la x3, test_data_base ;\
    li x4, 0 ;\
    li x5, 0

#define RVTEST_TESTDATA_LOAD_INT(_DATA_PTR, _DEST_REG) \
  lw _DEST_REG, 0(_DATA_PTR) ;\
  addi _DATA_PTR, _DATA_PTR, SIG_STRIDE

#define RVTEST_SIGUPD(_SIG_PTR, _LINK_REG, _TEMP_REG, _R, _INST_PTR, _STR_PTR) \
  sw _R, 0(_SIG_PTR) ;\
  addi _SIG_PTR, _SIG_PTR, SIG_STRIDE

#define RVTEST_CODE_END \
  la x30, tohost ;\
  li x31, 1 ;\
  sw x31, 0(x30) ;\
  rvtest_halt_loop: ;\
    j rvtest_halt_loop

#define RVTEST_DATA_BEGIN \
  .section .data ;\
  .align 4 ;\
  .globl test_data_base ;\
  test_data_base:

#define RVTEST_DATA_END \
  .align 4 ;\
  .globl scratch ;\
  scratch: ;\
    .fill 256, 4, 0x0

#define RVTEST_SIG_SETUP \
  .section .data ;\
  .align 4 ;\
  .globl signature_base ;\
  signature_base: ;\
    .fill SIGUPD_COUNT, 4, 0xdeadbeef ;\
  .globl signature_end ;\
  signature_end:

#endif
