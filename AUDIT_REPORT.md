# RV32I 5-Stage Pipelined Processor — Audit Report (Step 0 Corrected)

**Repository:** `https://github.com/sathviknalla/rv32i-5stage-pipeline`  
**Audit Date:** 2026-12-23  
**Summary Verdict:** Functional 58-check RV32I simulation **PASS**, Artix-7 FPGA OOC **passes 100.0 MHz** (output delays applied; 65 input ports still untimed), Sky130A ASIC is **DRC/LVS clean; setup timing met at TT and FF, fails at SS** (with DRV slew/cap/fanout violations listed verbatim below).

---

## 1. RTL Bugs Fixed
1. `alu` `ALUCtrl` mismatch fixed to match `control_unit` (all 10 R-type ops now correct).
2. Lost branch redirect on simultaneous load-use stall fixed (`.stall(stall && !pc_redirect)`).
3. Redundant operand isolation inside `alu` removed.
4. `instr_mem.v` and `data_mem.v` split out of `rv32i_core.v`.
5. `asic_sky130/config.json` fixed to reference `"dir::../rv32i_core.v"`.

---

## 2. Functional Verification (Icarus Verilog)
- `tests/gen_rv32i_tests.py` + `tb_rv32i_core.v`: **`PASS: All 58 RV32I checks passed in 292 cycles.`**
- Covers all 37 implemented instructions (`FENCE`, `ECALL`, `EBREAK` **not** implemented and silently act as NOPs), `x0` immutability, forwarding priority, load-use stall, and simultaneous load-use stall + taken branch redirect.
- **Not yet done:** Official `riscv-arch-test` (ACT4) + Spike lockstep, CoreMark/MHz, CPI breakdown, memory `valid/ready` handshake, AXI4-Lite SoC integration.

---

## 3. FPGA Implementation (Vivado 2025.2, Artix-7 `xc7a100tcsg324-1`, OOC)
- **Constraint:** `constraints.xdc` — `create_clock -period 10.000` (100.0 MHz) + `set_output_delay -clock clk 1.500 [all_outputs]`
- **Script:** `run_vivado.tcl` (reproducible from clean clone)
- **Post-Route Results (`reports/timing_impl.rpt`, `util_impl.rpt`, `power_impl.rpt`):**
  - **WNS:** **`+0.448 ns`** (`TNS = 0.000 ns`, **0 / 1,734** failing endpoints; 9.552 ns path)
  - **WHS:** **`+0.148 ns`** (`THS = 0.000 ns`, **0 / 1,734** failing endpoints)
  - **WPWS:** `+3.750 ns` (0 / 691 failing endpoints)
  - **Slice LUTs:** **1,050** (1.66%), **Slice Registers:** **603** (0.48%)
  - **Power (vectorless @ 100 MHz):** **19.0 mW** dynamic, **84.0 mW** static, **103.0 mW** total
- **Honest IO constraint disclosure:** `check_timing` reports **`no_output_delay (0)`** and **`no_input_delay (65)`**. Both instruction and data memories are excluded from this OOC run.

---

## 4. ASIC Physical Design — Sky130A (LibreLane `Classic` flow)
**Status:** **DRC/LVS clean; setup timing met at TT and FF, fails at SS.** (NOT full timing/DRV signoff.)
- Toolchain: LibreLane, Yosys `0.62`, OpenROAD `dcf36133a`, Magic, Netgen, KLayout `0.30.7`, Sky130A PDK (`8afc8346a5...`).
- Config: `asic_sky130/config.json` (fixed `dir::../rv32i_core.v`, `CLOCK_PERIOD = 20.0 ns`).

| Check / Metric | Value | Status / Notes |
| :--- | :--- | :--- |
| Routing / Magic DRC / KLayout DRC | **0 / 0 / 0** | PASS |
| Magic-vs-KLayout XOR / Netgen LVS | **0 / 0** | PASS (0 device/net/property diffs) |
| Die / Core Area | **233,125 / 216,951 µm²** | 12,943 std cells (56.27% util) |
| Setup WNS (`nom_tt_025C_1v80`) | **`+9.070 ns`** | ~91.5 MHz typical |
| Setup WNS (`nom_ff_n40C_1v95`) | **`+11.485 ns`** | ~117.4 MHz fast |
| Setup WNS (`nom_ss_100C_1v60`) | **`-1.133 ns`** | 30 violations |
| Setup WNS (`max_ss_100C_1v60`) | **`-1.544 ns`** | 48 violations (~46.4 MHz worst-case SS) |
| Total Setup Violations (9 corners) | **85** | Exclusively SS corners @ 20 ns |
| Total Hold Violations (9 corners) | **0** | `min_ff_n40C_1v95`: `+0.108 ns` |
| Max Slew Violations (worst / `nom_tt`) | **2,430 / 455** | Reported verbatim from `metrics.json` |
| Max Cap Violations (worst / `nom_tt`) | **14 / 1** | Reported verbatim from `metrics.json` |
| Max Fanout Violations | **36** | All 9 corners |
| Total Power (`nom_tt_025C_1v80`, vectorless) | **8.053 mW** | Internal 5.745 mW, Switching 2.308 mW, Leakage 228.9 nW |
| Local GDSII | `rv32i_core.gds` (18,155,020 B) | SHA256: `1cf0731252e32a54a00e49ac42db7146d4884a34be9bdde7b7cba5b616a5029a` |
