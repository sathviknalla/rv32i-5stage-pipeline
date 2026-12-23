# RV32I 5-Stage Pipelined Processor — Audit Report (Step 0 Complete)

**Repository:** `https://github.com/sathviknalla/rv32i-5stage-pipeline`  
**Audit Date:** 2026-12-23  
**Summary Verdict:** 58-check RV32I simulation **PASS**, Artix-7 FPGA OOC **passes `10.000 ns` (100.0 MHz) with ALL inputs & outputs timed** (`no_input_delay = 0`, `no_output_delay = 0`), Sky130A ASIC is **DRC/LVS clean; setup timing met at TT and FF, fails at SS** (exact DRV counts below).

---

## 1. RTL Bugs Fixed
1. `alu` `ALUCtrl` mismatch fixed to match `control_unit`.
2. Lost branch redirect on simultaneous load-use stall fixed (`.stall(stall && !pc_redirect)`).
3. Redundant operand isolation inside `alu` removed.
4. `instr_mem.v` and `data_mem.v` split out of `rv32i_core.v`.
5. `asic_sky130/config.json` fixed to `"dir::../rv32i_core.v"`.
6. `constraints.xdc` fixed to use Vivado's `get_ports -filter {DIRECTION == IN && NAME != clk}`.

---

## 2. Functional Verification (Icarus Verilog)
- `tests/gen_rv32i_tests.py` + `tb_rv32i_core.v`: **`PASS: All 58 RV32I checks passed in 292 cycles.`**
- Covers 37 implemented instructions (`FENCE`, `ECALL`, `EBREAK` not implemented).
- **Not yet done:** ACT4 `riscv-arch-test` + Spike lockstep, CoreMark, CPI breakdown, memory `valid/ready` handshake, AXI4-Lite SoC.

---

## 3. FPGA Implementation (Vivado 2025.2, Artix-7 `xc7a100tcsg324-1`, OOC)
- **Constraint:** `constraints.xdc` — `create_clock -period 10.000`, `set_input_delay 1.500` on all non-clk inputs, `set_output_delay 1.500` on all outputs.
- **Post-Route Results (`reports/timing_impl.rpt`, `util_impl.rpt`, `power_impl.rpt`):**
  - **Untimed check:** **`checking no_input_delay (0)`**, **`checking no_output_delay (0)`**
  - **WNS:** **`+0.448 ns`** (`TNS = 0.000 ns`, **0 / 1,999** failing endpoints)
  - **WHS:** **`+0.148 ns`** (`THS = 0.000 ns`, **0 / 1,999** failing endpoints)
  - **WPWS:** `+3.750 ns` (0 / 691 failing endpoints)
  - **Slice LUTs:** **1,050** (1.66%), **Slice Registers:** **603** (0.48%)
  - **Power (vectorless @ 100 MHz):** **19.0 mW** dynamic, **84.0 mW** static, **103.0 mW** total
  - *(Note: OOC excludes `instr_mem` and `data_mem`.)*

---

## 4. ASIC Physical Design — Sky130A (LibreLane `Classic` flow)
**Status:** **DRC/LVS clean; setup timing met at TT and FF, fails at SS.**

| Check / Metric | Value | Status / Notes |
| :--- | :--- | :--- |
| Routing / Magic DRC / KLayout DRC | **0 / 0 / 0** | PASS |
| Magic-vs-KLayout XOR / Netgen LVS | **0 / 0** | PASS (0 device/net/property diffs) |
| Die / Core Area | **233,125 / 216,951 µm²** | 12,943 std cells (56.27% util) |
| Setup WNS (`nom_tt_025C_1v80`) | **`+9.070 ns`** | ~91.5 MHz typical |
| Setup WNS (`nom_ff_n40C_1v95`) | **`+11.485 ns`** | ~117.4 MHz fast |
| Setup WNS (`nom_ss_100C_1v60`) | **`-1.133 ns`** | 30 violations |
| Setup WNS (`max_ss_100C_1v60`) | **`-1.544 ns`** | 48 violations (~46.4 MHz worst-case SS) |
| Total Setup / Hold Violations (9 corners) | **85 / 0** | Setup SS-only @ 20 ns; `min_ff` hold `+0.108 ns` |
| Max Slew / Cap / Fanout Violations | **2,430 (455 TT) / 14 (1 TT) / 36** | Verbatim from `metrics.json` |
| Total Power (`nom_tt_025C_1v80`, vectorless @ 50 MHz) | **8.053 mW** | Internal 5.745 mW, Switching 2.308 mW, Leakage 228.9 nW |
| Local GDSII | `rv32i_core.gds` (18,155,020 B) | SHA256: `1cf0731252e32a54a00e49ac42db7146d4884a34be9bdde7b7cba5b616a5029a` |
