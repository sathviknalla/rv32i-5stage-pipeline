# Step 1 Verification Evidence — ACT4 `rv32i/I` + Spike Lockstep

**Date:** 2026-12-23  
**Core RTL changes made in Step 1:**
- Added `parameter [31:0] RESET_PC = 32'h0000_0000` to `rv32i_core` (passed to `pc_reg`).
- Added WB-stage commit trace outputs (`commit_valid`, `commit_pc`, `commit_instr`, `commit_rd`, `commit_rd_data`, `commit_mem_addr`, `commit_mem_wdata`, `commit_mem_wmask`).
- **NOTE:** Prior Vivado 2025.2 (`180f1322`) and Sky130A LibreLane (`c8681b4c`) reports are now **STALE** with respect to the new `RESET_PC` / commit-trace ports until re-run.

## Commands Run
```bash
# 1. Existing 58-check self-checking suite (regression check)
iverilog -o sim_rv32i.vvp rv32i_core.v instr_mem.v data_mem.v tb_rv32i_core.v
vvp sim_rv32i.vvp

# 2. Official ACT4 tests/rv32i/I/ (38 non-fence tests, Verilator 4 MB unified mem vs Spike)
python3 verif/arch_test/run_act4.py

# 3. 100-seed random hazard-heavy instruction-by-instruction Spike lockstep
python3 verif/lockstep/run_lockstep.py 100 200
```

## Summary Results
| Suite | Result | Details | Log |
| :--- | :--- | :--- | :--- |
| Directed 58-check RV32I suite | **PASS** | 58/58 checks in 292 cycles | — |
| Official ACT4 `tests/rv32i/I/` | **38 PASS, 0 FAIL, 1 SKIP** | **9,706** `RVTEST_SIGUPD` words matched vs Spike | [`act4_summary.txt`](act4_summary.txt) |
| Spike Lockstep (random hazard-heavy) | **100 / 100 seeds PASS** | **28,051** retired instructions matched (0 mismatches) | [`lockstep_summary.txt`](lockstep_summary.txt) |

## Skipped Tests (Explicit)
- `I-fence-00.S`: `FENCE` instruction is not implemented in `rv32i_core`.

## What Is NOT Done / Known Limitations
- **Reference model used:** **Spike 1.1.1-dev** (`--isa=rv32i -m0x80000000:0x400000 -l --log-commits`), **not Sail** (`sail_riscv_sim` is not installed in this environment). Therefore, do **not** claim "official ACT4 Sail-certified". State accurately: *"Passes all 38 non-fence official ACT4 `tests/rv32i/I/` assembly tests against Spike and 100 random Spike lockstep seeds."*
- **`.insn 0x...` preprocessing:** Ubuntu 22.04 `binutils 2.35` lacks 1-arg `.insn 0x...`; `run_act4.py` rewrites `.insn 0x...` → `.word 0x...` on a temporary copy before assembling.
- **No misaligned load/store tests** (core does not support misaligned access).
- **No `Zicsr`, `ECALL`, `EBREAK`, `FENCE`**.
- **GitHub Actions CI** workflow is not yet added.
- **Vivado 2025.2 and LibreLane Sky130A** reports were NOT re-run after adding commit-trace ports (marked **STALE** above).
