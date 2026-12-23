# Autonomous Plan Progress (`PLAN_RV32I_SYSTOLIC.md`)

- **Processor repo:** `github.com/sathviknalla/rv32i-5stage-pipeline` (branch `soc-integration`, branched from `main` @ `60991ba14495562c78f02241eb35a4b4de726767`)
- **Array repo:** `github.com/sathviknalla/systolic-array` (branch `step4-power-saif`, branched from `main` @ `c5ffb2121837fe3b4cf4f48fa34fb8bb95f6edb1`)

| Phase | Task | Status | Commit | Evidence Path | Notes |
| :--- | :--- | :---: | :--- | :--- | :--- |
| P0 | Fresh clone & baseline reproduction | DONE | `60991ba` / `c5ffb21` | `evidence/p0/` | 58/58 directed, 38/38 ACT4, 100/100 lockstep, 100/100 bus lockstep, 38/38 bus ACT4, CoreMark exact match, systolic 4x4/8x8/16x16 exact match |
| P1 | Reconcile `evidence/step2/README.md` with `coremark_raw.log` | DONE | pending push | `scripts/gen_step2_readme.py`, `evidence/step2/README.md` | Old hand-typed README had pre-polish counts (`20,620`/`159,029`) from before `COMPILER_FLAGS` grew in `ee_printf`; now auto-generated (`20,659`/`159,068`) |
| P1 | 58-check directed suite on `rv32i_core_bus` w/ random delays | DONE | pending push | `verif/bus_test/tb_directed_bus.v`, `evidence/p1/directed_58_bus.txt` | All 4 configs (`FIX_LOAD_USE=0,1` x `MAX_DELAY=0,3`) PASS |
| P1 | Commit mutation tests script & logs | DONE | pending push | `verif/mutation/run_mutations.sh`, `evidence/p1/mutations.log` | Both `.stall(stall)` and `SRA->SRL` caught by directed & Spike lockstep |
| P1 | GitHub Actions CI | DONE | pending push | `.github/workflows/ci.yml` | Directed tests (both cores) + cached short Spike lockstep |
| P2 | `BRANCH_IN_EX` parameter in `rv32i_core_bus` | DONE | pending push | `evidence/p2/` | 100/100 lockstep, 38/38 ACT4, directed branch-ex & 58-check PASS for both. `BEX=0`: 0.8176 CM/MHz, WNS +0.219 ns (102.2 MHz), score 83.59. `BEX=1`: 0.9353 CM/MHz, WNS -0.735 ns (93.2 MHz), score 87.13 (default). |
| P3 | AXI4-Lite master adapters + cocotb | DONE | pending push | `evidence/p3/` | `cocotb 1.9.2` + `cocotbext-axi 0.1.24` on Icarus: IMEM 5,500 reads PASS + DMEM 5,500 txns PASS (11,000 total), 0 mismatches, 0 protocol errors |
| P4 | Accelerator AXI4-Lite wrapper | DONE | pending push | `evidence/p4/` | Vendored `c5ffb21`, ignored writes while busy, `docs/memory_map.md`, `tb_axi_systolic_p4`: 4,076 checks PASS, 1,000 random mats, 0 fails, 0 proto errs |
| P5 | SoC integration + C software | DONE | pending push | `evidence/p5/` | `rv32i_soc` w/ 64 KB TDP BRAM, console reg, 64-bit cycle cnt, accel `0x20000000`. Demo 1,000 mats: **0 mismatches**, SW `23,588,565` cyc, HW end-to-end `801,000` cyc (**29.45x** speedup), SA `12` cyc. AXI CoreMark: `0.1865` CM/MHz, CPI `7.2174` (sim, separate from zero-wait) |
| P6 | Full re-verification & functional coverage | DONE | pending push | `evidence/p6/` | 500/500 lockstep seeds (`140,309` insns, 0 mismatch), 38/38 ACT4 (`9,706` sig words), **57/57** reachable RTL coverage bins (**100.00%**, 0 holes) |
| P7 | FPGA (SoC top) & ASIC (`rv32i_core_bus`) | DONE | pending push | `evidence/p7/` | Vivado 2025.2 `rv32i_soc` (16 BRAM, 0 untimed ports): `BEX=0` WNS `+0.203 ns` (`102.1 MHz`), `5,144` LUT / `2,843` FF, `17 mW` dyn; `BEX=1` WNS `-0.513 ns` (`95.1 MHz`), `5,210` LUT / `2,839` FF, `19 mW` dyn. Sky130A `rv32i_core_bus`: DRC/LVS/XOR/hold `0`, `322,948 µm²`, `19,409` cells, TT `+6.047 ns`, SS `-4.757 ns` (`293` vio), `11.483 mW` vectorless @ 50 MHz |
| P8 | Matched SAIF power study (`systolic-array`) | DONE | pending push | `systolic-array/evidence/p8/` | 10/10 `funcsim` runs PASS (`1,000` mats/pt); `GATE=0`: `30→10 mW`, `GATE=1`: `32→10 mW`; gating delta `+6.7%` (0%) to `-7.7%` (75%); SAIF match 27.2–29.9% (`BLOCKED.md`) |
| P9 | Final fresh-clone audit & `FINAL_REPORT.md` | IN_PROGRESS | pending push | `FINAL_REPORT.md` | Pushing both branches & updating CV PDF |
