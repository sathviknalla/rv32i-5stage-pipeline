# P2 Evidence — `BRANCH_IN_EX` Tradeoff Study (`rv32i_core_bus`)

All numbers below are from raw logs in `evidence/p2/`:
- `directed_branch_ex.txt`
- `directed_58_bex.txt`
- `p2_regression_coremark.log`
- `vivado_bex0_timing.rpt`, `vivado_bex0_util.rpt`
- `vivado_bex1_timing.rpt`, `vivado_bex1_util.rpt`

| Setting | Lockstep (0..3 dly) | ACT4 (0..2 dly) | CoreMark/MHz (sim, perf) | CPI (perf) | Vivado WNS @ 10 ns | WHS | Est. fmax | LUT / FF | CM/MHz x fmax |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `BRANCH_IN_EX=0` (MEM) | `100/100` (`28,051` insns) | `38/38` (`9,706` words) | `0.8176` (`1,223,111` cyc) | `1.6446` | **`+0.219 ns`** (MET) | `+0.098 ns` | `102.2 MHz` | `1,259` / `1,286` | `83.59` |
| `BRANCH_IN_EX=1` (EX) | `100/100` (`28,051` insns) | `38/38` (`9,706` words) | **`0.9353`** (`1,069,218` cyc) | **`1.4387`** | **`-0.735 ns`** (`377` fail) | `+0.097 ns` | `93.2 MHz` | `1,338` / `1,280` | **`87.13`** |

**Decision (per plan rule):** `BRANCH_IN_EX=1` yields higher `CoreMark/MHz x achieved fmax` (`87.13` vs `83.59`, `+4.2%`), so `BRANCH_IN_EX=1` is kept as default in `rv32i_core_bus.v`. `BRANCH_IN_EX=0` remains available as a parameter for strict 100 MHz timing closure (`WNS +0.219 ns`, `0` failing endpoints).
