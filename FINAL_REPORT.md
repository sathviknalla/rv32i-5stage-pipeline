# Final Verification & Implementation Report (`PLAN_RV32I_SYSTOLIC.md`)

**Branches:**
- `github.com/sathviknalla/rv32i-5stage-pipeline` → branch `soc-integration` (from `main` @ `60991ba14495562c78f02241eb35a4b4de726767`)
- `github.com/sathviknalla/systolic-array` → branch `step4-power-saif` (from `main` @ `c5ffb2121837fe3b4cf4f48fa34fb8bb95f6edb1`)

## Claims, Measured Values & Evidence

| Claim | Measured Value | Evidence Log | Label |
| :--- | :--- | :--- | :--- |
| Directed 58-check suite (`rv32i_core`, old core) | `58/58 PASS` in `292` cycles | `evidence/p0/make_test.log` | Simulation |
| Directed 58-check suite (`rv32i_core_bus`, random 0..3 dly) | `58/58 PASS` (`FIX_LOAD_USE=0/1`, `BEX=0/1`) | `evidence/p1/directed_58_bus.txt`, `evidence/p2/directed_58_bex.txt` | Simulation |
| Mutation tests (`.stall(stall)`, `SRA -> SRL`) | Both caught by directed TB & Spike lockstep | `evidence/p1/mutations.log` | Simulation |
| Official ACT4 `tests/rv32i/I/` (vs Spike 1.1.1-dev) | `38/38 PASS` (`1` SKIP: `I-fence-00`), `9,706` sig words | `evidence/p6/p6_lockstep_act4_cov.log` | Simulation (Spike ref, not Sail) |
| Spike lockstep (500 seeds, random 0..3 cyc delays) | `500/500 PASS`, `140,309` insns, `0` mismatches | `evidence/p6/p6_lockstep_act4_cov.log` | Simulation |
| Functional RTL coverage (`rv32i_core_bus`, `BEX=1`) | `57/57` reachable bins (`100.00%`, `0` holes) | `evidence/p6/coverage_report.txt` | Simulation |
| CoreMark zero-wait `BEX=0` (`0,0,0x66`, 1 iter) | `0.8176` CM/MHz, CPI `1.6446`, `1,223,111` cyc | `evidence/p2/p2_regression_coremark.log` | Simulation, NOT reportable |
| CoreMark zero-wait `BEX=1` (`0,0,0x66`, 1 iter) | `0.9353` CM/MHz, CPI `1.4387`, `1,069,218` cyc | `evidence/p2/p2_regression_coremark.log` | Simulation, NOT reportable |
| `rv32i_core_bus` Vivado 2025.2 OOC @ 10 ns (`BEX=0`) | WNS `+0.219 ns` (`102.2 MHz`), `1,259` LUT / `1,286` FF | `evidence/p2/vivado_bex0_timing.rpt` | Post-route OOC |
| `rv32i_core_bus` Vivado 2025.2 OOC @ 10 ns (`BEX=1`) | WNS `-0.735 ns` (`93.2 MHz`), `1,338` LUT / `1,280` FF | `evidence/p2/vivado_bex1_timing.rpt` | Post-route OOC |
| AXI4-Lite master adapters (`cocotb 1.9.2` + `cocotbext-axi 0.1.24`) | `11,000` random txns (`5,500` IMEM + `5,500` DMEM), `0` errs | `evidence/p3/cocotb_imem_summary.log`, `cocotb_dmem_summary.log` | Simulation |
| AXI4-Lite 4x4 systolic slave wrapper (`c5ffb21` vendored) | `4,076` checks PASS, `1,000` random mats, `0` proto errs | `evidence/p4/axi_systolic_p4.log` | Simulation |
| SoC 1,000-matrix demo (`rv32i_soc`, no M ext in SW) | `0` mismatches; SW `23,588,565` vs HW `801,000` cyc (**`29.45x`**); SA `12` cyc | `evidence/p5/soc_demo_1000.log` | Simulation |
| SoC AXI4-Lite CoreMark (`BEX=1`, `0,0,0x66`, 1 iter) | `0.1865` CM/MHz, CPI `7.2174`, `5,361,418` cyc | `evidence/p5/coremark_axi.log` | Simulation, NOT reportable |
| `rv32i_soc` Vivado 2025.2 @ 10 ns (`BEX=0`) | WNS `+0.203 ns` (`102.1 MHz`), `5,144` LUT / `2,843` FF / `16` BRAM, `17 mW` dyn, `0` untimed | `evidence/p7/soc_bex0_*.rpt` | Post-route OOC, vectorless power |
| `rv32i_soc` Vivado 2025.2 @ 10 ns (`BEX=1`) | WNS `-0.513 ns` (`95.1 MHz`), `5,210` LUT / `2,839` FF / `16` BRAM, `19 mW` dyn, `0` untimed | `evidence/p7/soc_bex1_*.rpt` | Post-route OOC, vectorless power |
| `rv32i_core_bus` LibreLane Sky130A (`20.0 ns`) | DRC/LVS/XOR/hold `0`; `322,948 µm²`, `19,409` cells; TT `+6.047 ns`, SS `-4.757 ns` (`293` vio); `11.483 mW` | `evidence/p7/asic_metrics.json` | Post-route GDSII, vectorless, NOT full signoff |
| `systolic_array` `4x4`/`8x8`/`16x16` vs Python golden | `4x4` (100), `8x8` (100), `16x16` (20) PASS; `12`/`24`/`48` cyc | `systolic-array/evidence/p0/golden_model.log` | Simulation |
| `systolic_array` matched SAIF power (0–90% zeros, 1k mats/pt) | `GATE=0`: `30→10 mW` (`4.32→1.44 nJ`); `GATE=1`: `32→10 mW` (`4.61→1.44 nJ`); gating delta `+6.7%` (0%) to `-7.7%` (75%) | `systolic-array/evidence/p8/p8_power_summary.txt` | Post-route funcsim SAIF (27–30% match) |

## Old-core numbers (superseded)
- Original `rv32i_core.v` Vivado 2025.2 OOC @ 10 ns (`1,050` LUTs, `603` FFs, WNS `+0.448 ns`, `19.0 mW` vectorless dynamic) and `asic_sky130/` (`sky130_run1`, `233,125 µm²`, `12,943` cells, `8.053 mW`) belong to the **old core without `valid/ready` or LSU**.

## Not Verified / Known Limits
- Sail golden model not installed (`Spike 1.1.1-dev` used for ACT4 & lockstep).
- `FENCE`, `ECALL`, `EBREAK` not implemented (`I-fence-00` skipped).
- CoreMark scores are single-iteration simulation runs (< 10 s), **not reportable**.
- `BLOCKED.md` lists `timesim` SDF mismatch (worked around via `funcsim`), 27–30% SAIF match rate, and Sky130A SS-corner setup/DRV violations.
