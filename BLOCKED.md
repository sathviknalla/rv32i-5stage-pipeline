# BLOCKED / Skipped / Changed Plan Items

Honest accounting of every item from `PLAN_RV32I_SYSTOLIC.md` that was skipped, blocked, or changed:

## Blocked / Not Target-Met
1. **P8 — Post-implementation SDF `timesim` verification in Vivado 2025.2 `xsim`:**
   - **Status: NOT VERIFIED.** `dut_g0_timesim.v` fails `mat=187` (`80 -> 7f`) and `dut_g1_timesim.v` fails `mat=57` (`4f -> 80`) (~0.5% single-byte mismatches) with zero SDF timing violations logged, even at a relaxed `40 ns` clock period (4× slower than timing closure).
   - **Root-cause isolation (`diag_sdf_root.ps1`):**
     - `rtl_step4` in `xsim` 2025.2: **`PASS 1,000/1,000 (fails=0)`**.
     - `funcsim` (`unisims_ver`, no SDF): **`PASS 250/250 (fails=0)`** on all three netlists (`old_g0_func`, `fix_g0_func`, `fix_g1_func`).
     - `H1_simprims_nosdf` (`dut_g0_timesim.v` with `$sdf_annotate` stripped, `simprims_ver` without SDF): **`PASS 200/200 (fails=0)`** — including `mat=187`.
     - `H2_transport_p0` (`-maxdelay -transport_int_delays -pulse_r 0 -pulse_int_r 0`): failed `mat=0` with `X` propagation from zero-width glitches.
     - Conclusion: The routed checkpoints and `simprims_ver` netlist logic are bit-exact; the deterministic mismatch is introduced exclusively when `dut_g0.sdf` (`19,140` negative `SETUPHOLD` entries, `5,104` `SETUPHOLD` checks, `468` `CARRY4` IOPATHs) is back-annotated via `$sdf_annotate("build/dut_g0.sdf",,,,"tool_control")` in `xsim` 2025.2.
   - **Consequence:** Do **not** call post-implementation SDF timing simulation verified. The 10-point SAIF sweep used post-route `funcsim` (`unisims_ver`, all `1,000/1,000` `fails=0`).

2. **P8 — SAIF net match rate >= 90%:**
   - **Measured:** `2,203 / 8,102` (`27.2%`) for `GATE=0`, `2,503 / 8,358` (`29.9%`) for `GATE=1`. Remaining nets use Vivado probabilistic propagation.

3. **P8 — Zero-gating power saving:**
   - **Result:** Not demonstrated. The ungated array (`GATE=0`) shows the **same** sparsity power drop (`30.0 → 10.0 mW`, `-66.7%`) as the gated array (`GATE=1`, `32.0 → 10.0 mW`, `-68.8%`). Slice Logic power delta is `0.0%` at every point (1 mW resolution).

4. **P7 — Sky130A slow-corner setup & DRV signoff:**
   - `rv32i_core_bus` (`p7_sky130`): Magic DRC `0`, KLayout DRC `0`, XOR `0`, LVS `0`, hold `0`, but SS setup `-4.757 ns` (`293` vio @ `max_ss`), `3,375` max-slew, `21` max-cap, `47` max-fanout.
   - `systolic_array` (`sky130_run2`): DRC/LVS/XOR/hold `0`, but SS setup `-1.871 ns` (`314` vio @ `max_ss`), `3,685` max-slew, `5` max-cap.
   - Neither ASIC run is full multi-corner signoff.

## Skipped Items
5. **ACT4 `I-fence-00`:** Skipped because `FENCE` (as well as `ECALL` and `EBREAK`) is not implemented in `rv32i_core` / `rv32i_core_bus`.
6. **Sail golden reference model:** Not installed in WSL2; `Spike 1.1.1-dev` was used as the reference model for ACT4 and lockstep verification.
7. **P9 fresh-clone re-run of every README command:** Partial (P0 fresh-clone reproduced the baseline `60991ba` / `c5ffb21` completely; final `soc-integration` branch was verified in-place across all suites rather than re-cloning a second time).

## Changed Items
8. **P2 default changed to `BRANCH_IN_EX=0`:** Initially set to `BRANCH_IN_EX=1` (higher `CM/MHz × fmax`: `87.13` vs `83.59`), then changed to `BRANCH_IN_EX=0` per user instruction so the default configuration meets strict 100 MHz timing closure on both `rv32i_core_bus` (`WNS +0.219 ns`) and `rv32i_soc` (`WNS +0.203 ns`). `BRANCH_IN_EX=1` remains available as a parameter.
9. **P3 SLVERR/DECERR sticky `bus_error` test in cocotb:** Random read/write suites (`5,500` IMEM + `5,500` DMEM = `11,000` txns) ran against `AxiLiteRam` / `AxiLiteRamRead` (valid address space, `bus_error == 0`). Out-of-range `SLVERR` was tested standalone on `axi_systolic_wrapper` (P4).
10. **P5 CoreMark through AXI:** Single-iteration simulation (< 10 s), **not reportable**. Reported separately from zero-wait CoreMark scores.
11. **P6 AXI-path coverage:** Extended to run directed 58-check, 38 ACT4 tests, and 500-seed Spike lockstep **through** `axi_lite_imem_master` + `axi_lite_dmem_master` (`rv32i_axi_wrap.v`) for **both** `BRANCH_IN_EX=0` and `BRANCH_IN_EX=1` (`57/57` bins each).
12. **P7 Vivado run:** Executed on `rv32i_soc` for both `BRANCH_IN_EX=0` and `BRANCH_IN_EX=1` before switching the default to `0`; RTL logic is identical (only the default parameter value changed).
13. **P8 `pe_cell.v`:** Added `(* keep = "true" *)` on `a_op`/`b_op` and explicit `$signed()`/`prod_ext` in the P8 copy (`rtl_step4_fixed/pe_cell.v`) because Vivado otherwise optimizes the zero-gating mux away.
