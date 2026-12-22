# RV32I 5-Stage Pipelined Processor — Complete Verification & Signoff Audit Report

**Repository:** `https://github.com/sathviknalla/rv32i-5stage-pipeline`  
**Audit Date:** 2026-12-22  
**Purpose:** Exhaustive factual summary of RTL fixes, functional verification, Xilinx Vivado 2025.2 FPGA implementation, and LibreLane (OpenLane 2) Sky130A ASIC RTL-to-GDSII physical design. All numbers are taken verbatim from tool outputs and committed report files (`reports/` and `asic_sky130/`).

---

## 1. Critical RTL Bugs Fixed
1. **`alu` `ALUCtrl` mismatch (`rv32i_core.v`):**
   - Previously, `alu` used different 4-bit opcodes than `control_unit` (only `ADD` matched; `SUB`, `SLL`, `SLT`, `SLTU`, `XOR`, `SRL`, `SRA`, `OR`, `AND` produced wrong results).
   - Fixed `alu` case encoding to match `control_unit` (`0000` ADD, `0001` SUB, `0010` SLL, `0011` SLT, `0100` SLTU, `0101` XOR, `0110` SRL, `0111` SRA, `1000` OR, `1001` AND).
2. **Dropped branch redirect on simultaneous load-use stall (`rv32i_core.v`):**
   - Previously, `pc_reg` received `.stall(stall)`, which suppressed PC updates even when `pc_redirect` was asserted in MEM on the same cycle.
   - Fixed to `.stall(stall && !pc_redirect)`.
3. **Duplicate operand isolation removed (`rv32i_core.v`):**
   - Removed redundant `op_a`/`op_b` gating inside `alu` (external `alu_in_a`/`alu_in_b` isolation in `rv32i_core` already isolates `LUI`, `AUIPC`, `JAL`, and bubbles).
4. **Module separation for clean ASIC/FPGA synthesis:**
   - Moved `instr_mem` to `instr_mem.v` and `data_mem` to `data_mem.v`; `rv32i_core.v` now contains only synthesizable pipeline core logic.

---

## 2. Functional Verification (Icarus Verilog)
- **Generator:** `tests/gen_rv32i_tests.py` (Python RV32I assembler → 279-instruction `imem.mem`).
- **Testbench:** `tb_rv32i_core.v` (writes `1` to `0x0000_0FFC` **only** if every check passes; writes `(test_id << 1)` and calls `$fatal(1)` on the first failure; `$fatal(1)` on timeout).
- **Command:**
  ```bash
  python tests/gen_rv32i_tests.py
  iverilog -o sim_rv32i.vvp rv32i_core.v instr_mem.v data_mem.v tb_rv32i_core.v
  vvp sim_rv32i.vvp
  ```
- **Observed Result:**
  ```text
  PASS: All 58 RV32I checks passed in 292 cycles.
  ```
- **Coverage:** All **37 implemented RV32I instructions** (excluding `FENCE`, `ECALL`, `EBREAK`):
  - R-type (10): `ADD`, `SUB`, `SLL`, `SLT`, `SLTU`, `XOR`, `SRL`, `SRA`, `OR`, `AND`
  - I-type ALU (9): `ADDI`, `SLTI`, `SLTIU`, `XORI`, `ORI`, `ANDI`, `SLLI`, `SRLI`, `SRAI`
  - Loads (5): `LB`, `LH`, `LW`, `LBU`, `LHU`
  - Stores (3): `SB`, `SH`, `SW`
  - Branches (6, taken & not-taken): `BEQ`, `BNE`, `BLT`, `BGE`, `BLTU`, `BGEU`
  - Jumps (2): `JAL`, `JALR`
  - Upper Imm (2): `LUI`, `AUIPC`
  - Hazards & Edge Cases: `x0` immutability, MEM→EX and WB→EX forwarding priority, load-use stall, **simultaneous load-use stall + taken branch redirect**, negative/sign-extension edge values (`0x8000_0000`, `-5`, `0xDEADBEEF`).

**Not yet done (honest disclosure):**
- Official `riscv-tests` / `riscv-arch-test` suite and Spike lockstep comparison have **not** been run.
- CoreMark/MHz and CPI benchmark have **not** been run.
- No CSRs, exceptions, interrupts, M-extension, C-extension, or AXI4-Lite/APB bus.

---

## 3. FPGA Synthesis & Implementation (Vivado 2025.2, Out-Of-Context)
- **Target Device:** Xilinx Artix-7 (`xc7a100tcsg324-1`)
- **Constraint:** `constraints.xdc` — `create_clock -period 11.000` (**90.91 MHz** target)
- **Script:** `run_vivado.tcl`
- **Reports:** `reports/timing.rpt`, `reports/timing_impl.rpt`, `reports/util.rpt`, `reports/util_impl.rpt`, `reports/power.rpt`, `reports/power_impl.rpt`

| Metric | Post-Synth (`timing.rpt`) | Post-Route (`*_impl.rpt`) |
| :--- | :--- | :--- |
| Setup Slack (`WNS`) | `+1.872 ns` | **`+1.002 ns`** (`9.998 ns` critical path, **~100.02 MHz** Fmax) |
| Total Negative Slack (`TNS`) | `0.000 ns` | **`0.000 ns`** (0 / 1,633 failing endpoints) |
| Hold Slack (`WHS`) | `+0.266 ns` | **`+0.127 ns`** |
| Total Hold Slack (`THS`) | `0.000 ns` | **`0.000 ns`** (0 / 1,633 failing endpoints) |
| Pulse Width Slack (`WPWS`) | `+4.250 ns` | `+4.250 ns` (0 / 691 failing endpoints) |
| Slice LUTs | — | **1,043** (1.65% of 63,400) |
| Slice Registers (FF) | — | **603** (0.48% of 126,800) |
| Dynamic Power (vectorless) | — | **17.0 mW** (`0.017 W`) |
| Device Static Power | — | **84.0 mW** (`0.084 W`) |
| Total On-Chip Power | — | **101.0 mW** (`0.101 W`) |

**Note:** FPGA power (`17.0 mW` dynamic) is a **vectorless** Vivado OOC estimate, NOT SAIF-annotated against a real program.

---

## 4. ASIC Physical Design — Sky130A RTL-to-GDSII (LibreLane / OpenLane 2)
- **Toolchain (WSL2 Ubuntu 22.04, Nix 2.36.1):**
  - LibreLane (`Classic` flow, `run_tag = sky130_run1`)
  - Yosys `0.62`
  - OpenROAD `dcf36133a369abc8f3c5e5738cd4d82e4903c0e0`
  - KLayout `0.30.7`, Magic, Netgen
  - Sky130A PDK (`8afc8346a57fe1ab7934ba5a6056ea8b43078e71`) via Ciel
- **Config:** `asic_sky130/config.json` (`CLOCK_PERIOD = 20.0 ns` / 50 MHz target, `FP_CORE_UTIL = 40%`, `PL_TARGET_DENSITY_PCT = 50%`)
- **Full Metrics:** `asic_sky130/metrics.json`, `asic_sky130/rv32i_core.sdc`, `asic_sky130/manufacturability.rpt`

### Check 1 — Physical Signoff Verification
| Check | Metric Key | Value | Status |
| :--- | :--- | :--- | :--- |
| Detailed Routing DRC | `route__drc_errors` | **0** | PASS |
| Magic DRC | `magic__drc_error__count` | **0** | PASS |
| KLayout DRC | `klayout__drc_error__count` | **0** | PASS |
| Magic vs KLayout XOR | `design__xor_difference__count` | **0** | PASS |
| Netgen LVS Errors | `design__lvs_error__count` | **0** | PASS |
| LVS Device Diffs | `design__lvs_device_difference__count` | **0** | PASS |
| LVS Net Diffs | `design__lvs_net_difference__count` | **0** | PASS |
| LVS Property Fails | `design__lvs_property_fail__count` | **0** | PASS |

### Check 2 — Area, Multi-Corner STA & Power
| Metric | Value | Notes |
| :--- | :--- | :--- |
| Die Area | **233,125 µm²** (`0.233 mm²`) | Sky130A `sky130_fd_sc_hd` |
| Core Area | **216,951 µm²** (`0.217 mm²`) | |
| Standard Cell Count | **12,943** | Utilization: **56.27%** |
| Setup WNS (`nom_tt_025C_1v80`) | **`+9.070 ns`** | Implied path ~10.93 ns (**~91.5 MHz** typical) |
| Setup WNS (`nom_ff_n40C_1v95`) | **`+11.485 ns`** | Implied path ~8.51 ns (**~117.4 MHz** fast) |
| Setup WNS (`nom_ss_100C_1v60`) | **`-1.133 ns`** | Worst-case SS slow corner @ 20 ns |
| Setup WNS (`max_ss_100C_1v60`) | **`-1.544 ns`** | Implied path ~21.54 ns (**~46.4 MHz** worst-case SS) |
| Hold WNS (`nom_tt_025C_1v80`) | **`+0.330 ns`** | |
| Hold WNS (`min_ff_n40C_1v95`) | **`+0.108 ns`** | |
| Hold WNS (`max_ss_100C_1v60`) | **`+0.884 ns`** | |
| Setup Violations (across 9 corners) | **85** | Exclusively in `ss_100C_1v60` corners @ 20 ns |
| Hold Violations (across 9 corners) | **0** | Clean across all 9 corners |
| Total Power (`nom_tt_025C_1v80`) | **8.053 mW** | Internal: 5.745 mW, Switching: 2.308 mW, Leakage: 228.9 nW |

### Check 3 — Final Output Artifacts (Generated Locally in WSL2)
GDS/DEF/netlist binaries are omitted from Git due to size; exact sizes & SHA256 below:
- `gds/rv32i_core.gds`: **18,155,020 bytes** — SHA256: `1cf0731252e32a54a00e49ac42db7146d4884a34be9bdde7b7cba5b616a5029a`
- `def/rv32i_core.def`: **11,116,058 bytes**
- `nl/rv32i_core.nl.v`: **2,597,269 bytes**
- `pnl/rv32i_core.pnl.v`: **5,021,021 bytes**
- `sdc/rv32i_core.sdc`: **31,667 bytes** (committed in `asic_sky130/`)
- `metrics.json`: **18,030 bytes** (committed in `asic_sky130/`)

---

## 5. Known Warnings & Honest Disclosures
- **Worst-case SS corner setup timing:** Closes at ~46.4 MHz (`max_ss_100C_1v60`: `-1.544 ns` @ 20 ns). Typical (`nom_tt_025C_1v80`) closes with `+9.070 ns` margin (~91.5 MHz).
- **Max Slew / Max Cap warnings:** OpenROAD reported max_slew and max_cap violations on some high-fanout/generic-SDC nets across corners (no `PNR_SDC_FILE`/`SIGNOFF_SDC_FILE` IO delay constraints were provided, using LibreLane fallback SDC).
- **No `VSRC_LOC_FILES`:** IR drop analysis ran without custom pad/bump voltage source locations (normal for macro-level block runs).
- **Open-source Sky130A vs. Cadence Genus/Innovus:** This run uses **LibreLane (Yosys/OpenROAD/Magic/Netgen/KLayout)** on **Sky130A (130 nm)**, NOT Cadence Genus/Innovus.
