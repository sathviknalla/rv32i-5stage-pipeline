# BLOCKED / Known Limitations

Items that did not hit the original plan target after diagnosis (documented honestly per plan rules):

1. **P8: `timesim` (`simprims_ver` + SDF) mismatch in Vivado 2025.2 `xsim`**
   - Symptom: `dut_g0_timesim.v` fails `mat=187` (`80 -> 7f`) and `dut_g1_timesim.v` fails `mat=57` (`4f -> 80`) (~0.5% single-byte mismatches) with zero SDF timing violations logged — even at a relaxed `40 ns` clock period (4× slower than timing closure).
   - Verification: Both `rtl_step4` (`xsim` 2025.2) and all three `funcsim` (`unisims_ver`, no SDF) netlists (`old_g0_func`, `fix_g0_func`, `fix_g1_func`) passed `100%` (`fails=0`), proving the routed checkpoints are functionally correct.
   - Workaround used: Completed the full 10-point SAIF power sweep (`1,000` matrices × `5` sparsities × `2` gates = `10,000` matrices, all `fails=0`) using post-route `funcsim` (`unisims_ver`).

2. **P8: SAIF net match rate < 90% target**
   - Measured: `2,503 / 8,358` (`29.9%`) for `GATE=1`, `2,203 / 8,102` (`27.2%`) for `GATE=0`. Remaining nets use Vivado probabilistic propagation.

3. **P7: Sky130A slow-corner setup & DRV violations**
   - Both `rv32i_core_bus` (`p7_sky130`, SS `-4.757 ns`, `293` vio, `3,375` max-slew) and `systolic_array` (`sky130_run2`, SS `-1.871 ns`, `314` vio) are DRC/LVS/XOR/hold clean (`0` errors) but are **not** full multi-corner signoff.

4. **P1/P6: `I-fence-00` skipped**
   - `FENCE`, `ECALL`, and `EBREAK` are not implemented in `rv32i_core` / `rv32i_core_bus`.
