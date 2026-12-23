# Step 2 Evidence — Memory `valid/ready` Handshake + CoreMark

**Date:** 2026-12-23  
**New RTL:** `rtl/rv32i_core_bus.v` (backward-compatible; reuses `reg_file`, `control_unit`, `imm_gen`, `forward_unit`, `alu`, `branch_resolve` from `rv32i_core.v`)  
- Full `imem_valid/ready/addr/rdata` and `dmem_valid/ready/addr/we/wstrb/wdata/rdata` handshake.
- Internal LSU (byte/halfword lane shifting, byte strobes, load sign/zero extension).
- Single-issue guarantee for stalled loads/stores (`dmem_done` / `imem_done` latches).
- Branch-redirect-during-pending-fetch handling (`pending_redirect` / `pending_target`).
- Parameterized false load-use stall fix (`parameter FIX_LOAD_USE = 1`).
- 64-bit hardware performance counters (`perf_cycles`, `perf_retired`, `perf_lu_stalls`, `perf_br_flushes`, `perf_imem_waits`, `perf_dmem_waits`).

## 1. Random Memory Stall Regression (`bus_regression.txt`)
- **Lockstep (0..3 cycle independent random `imem`/`dmem` delays):** **`100/100` seeds PASS**, `28,051` instructions matched vs Spike (`imem_waits = 51,808`, `dmem_waits = 10,127`, `0` mismatches).
- **ACT4 `tests/rv32i/I/` (0..2 cycle random delays):** **`38/38` PASS** (`1` SKIP: `I-fence-00`), `9,706` signature words matched vs Spike.
- **Directed 58-check regression on `rv32i_core.v` (`directed_58.txt`):** `58/58` checks **PASS** in `292` cycles.

## 2. CoreMark Simulation Results (`coremark_summary.txt`, `coremark_raw.log`)
**Label: SIMULATION, NOT REPORTABLE** (1 iteration; 0-wait-state memory handshake; 64 KB RAM @ `0x8000_0000`; `TOTAL_DATA_SIZE = 2000`; `riscv64-unknown-elf-gcc 10.2.0 -march=rv32i -mabi=ilp32 -O2 -lgcc`).

| Config | Seeds | Status | Timed Cycles | CoreMark/MHz (sim) | CPI | LU Stalls | BR Flushes |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `FIX_LOAD_USE=0` | `0,0,0x66` | **PASS** | `1,223,142` | **`0.8176`** | **`1.645`** | `20,620` | `159,029` |
| `FIX_LOAD_USE=1` | `0,0,0x66` | **PASS** | `1,223,111` | **`0.8176`** | **`1.645`** | `20,575` (-45) | `159,027` |
| `FIX_LOAD_USE=0` | `0x3415,0x3415,0x66` | **PASS** | `1,316,545` | **`0.7596`** | **`1.651`** | `21,085` | `172,200` |
| `FIX_LOAD_USE=1` | `0x3415,0x3415,0x66` | **PASS** | `1,316,514` | **`0.7596`** | **`1.651`** | `21,040` (-45) | `172,200` |

**CRCs validated:**
- Perf (`0,0,0x66`): `seedcrc = 0xe9f5`, `crclist = 0xe714`, `crcmatrix = 0x1fd7`, `crcstate = 0x8e3a`, `crcfinal = 0xe714` (`Correct operation validated.`).
- Val (`0x3415,0x3415,0x66`): `seedcrc = 0x18f2`, `crclist = 0xe3c1`.

**Cycle breakdown insight:** Fixing false load-use stalls removed **45 stalls across the entire binary** — **31 cycles inside the timed CoreMark region** (`1,223,142 → 1,223,111` for perf, `1,316,545 → 1,316,514` for val) and **14 stalls in untimed startup/`ee_printf`**. **Branch flushes (`159,027 × 3 = 477,081` cycles ≈ 37.6% of total runtime)** dominate CPI because branches resolve in the `MEM` stage.

## Disclosures / Not Done
- `core_portme.c` `time_in_secs()` prints integer `ticks / 100000` (displays `12` / `13`) — that is NOT 12 real seconds; CoreMark here is strictly **simulation, not reportable**.
- `rv32i_core_bus.v` has **not** yet been run through Vivado or LibreLane (FPGA/ASIC reports remain tied to `rv32i_core.v` from Step 0).
- Step 3 (AXI4-Lite SoC integration) is next once approved.
