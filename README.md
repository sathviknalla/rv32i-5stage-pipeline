# RV32I 5-Stage Pipelined Processor & AXI4-Lite Systolic SoC

Verilog implementation of a 32-bit RV32I (37 instructions; `FENCE`, `ECALL`, `EBREAK` not implemented) 5-stage pipelined processor with full data forwarding, hazard handling, valid/ready memory handshake, internal LSU, parameterized branch resolution (`BRANCH_IN_EX=0/1`, **default `0`** for strict 100 MHz closure), AXI4-Lite master adapters, and an integrated 4x4 INT8 zero-gating systolic array accelerator SoC.

See [FINAL_REPORT.md](FINAL_REPORT.md) (auto-generated from raw logs) and [BLOCKED.md](BLOCKED.md) (every skipped, blocked, or changed plan item).

## Block Diagram
```text
+----------------------------------------------------------------------+
| rv32i_soc (Vivado 2025.2, xc7a100tcsg324-1, 16 BRAM tiles inferred)  |
|                                                                      |
|  +-----------------------+     +------------------+                  |
|  | rv32i_core_bus        |---->| axi_lite_imem_m  |---> BRAM Port A  |
|  | 5-stage RV32I + LSU   |     +------------------+     (0x8000_0000)|
|  | FIX_LOAD_USE=1        |                                 64 KB TDP |
|  | BRANCH_IN_EX=0/1      |     +------------------+                  |
|  | (default: 0)          |---->| axi_lite_dmem_m  |---> Interconnect |
|  +-----------------------+     +------------------+       |  |  |  | |
|                                    BRAM Port B <----------+  |  |  | |
|                                    Console reg (0x1000_0000)-+  |  | |
|                                    64-bit cyc  (0x1000_1000/4)--+  | |
|                                    4x4 Systolic (0x2000_0000)------+ |
+----------------------------------------------------------------------+
```

## Memory Map
Full register specification in [docs/memory_map.md](docs/memory_map.md).
- `0x8000_0000` — 64 KB dual-port, synchronous, byte-enable BRAM (instruction + data)
- `0x1000_0000` — Write-only console register (top-level `console_valid` / `console_data[7:0]`)
- `0x1000_1000` / `0x1000_1004` — Read-only 64-bit cycle counter (low / high)
- `0x2000_0000` — 4x4 INT8 systolic array accelerator (`axi_systolic_wrapper.v`, vendored from `systolic-array@c5ffb21`)

## Key Results (all traced to raw logs in `evidence/`)
- **Directed 58-check suite:** `PASS` on `rv32i_core` (`292` cyc) and **through AXI4-Lite path** (`rv32i_axi_wrap`, `BEX=0`: `2,066` cyc; `BEX=1`: `2,010` cyc; `0` proto errs) — `evidence/axi_path/axi_path_all.log`.
- **Mutation checks:** `.stall(stall)` and `SRA -> SRL` both caught by directed TB and Spike lockstep — `evidence/p1/mutations.log`.
- **Official ACT4 `tests/rv32i/I/` through AXI (Spike 1.1.1-dev ref):** `38/38 PASS` (`I-fence-00` skipped), `9,706` signature words for **both** `BRANCH_IN_EX=0` and `BRANCH_IN_EX=1`.
- **Spike lockstep through AXI (500 seeds, random back-pressure on all 5 channels):** `500/500 PASS`, `140,309` instructions matched, `0` mismatches, `0` protocol errors for **both** `BRANCH_IN_EX=0` and `BRANCH_IN_EX=1`.
- **Functional RTL coverage through AXI:** `57/57` reachable bins hit (`100.00%`, `0` holes) for **both** `BRANCH_IN_EX=0` and `BRANCH_IN_EX=1` — `evidence/axi_path/coverage_bex0.txt`, `coverage_bex1.txt`.
- **CoreMark (simulation, NOT reportable, 1 iter, `0,0,0x66`):**
  - Zero-wait `BRANCH_IN_EX=0`: `0.8176` CM/MHz, CPI `1.6446`, `1,223,111` cyc
  - Zero-wait `BRANCH_IN_EX=1`: `0.9353` CM/MHz, CPI `1.4387`, `1,069,218` cyc
  - AXI4-Lite SoC **`BRANCH_IN_EX=0` (default)**: `0.1631` CM/MHz, CPI `8.2467`, `6,130,883` ticks
  - AXI4-Lite SoC `BRANCH_IN_EX=1`: `0.1865` CM/MHz, CPI `7.2174`, `5,361,418` ticks
- **AXI4-Lite master adapters (`cocotb 1.9.2` + `cocotbext-axi 0.1.24`):** `11,000` random txns (`5,500` IMEM + `5,500` DMEM), `0` mismatches, `0` protocol violations — `evidence/p3/`.
- **AXI4-Lite 4x4 systolic wrapper:** `4,076` checks PASS, `1,000` random signed matrices, `0` fails, `0` protocol errors — `evidence/p4/`.
- **SoC 1,000-matrix demo (simulation, no hardware multiplier; HW timed end-to-end incl. MMIO & polling):**
  - **`BRANCH_IN_EX=0` (default):** `0` mismatches; SW `27,253,925` cyc vs HW `842,000` cyc (**`32.36x`** measured; ~30x across compilers, raw systolic `12` cyc) — `evidence/axi_path/soc_demo_bex0.log`.
  - *(Note: earlier `BRANCH_IN_EX=1` demo figure is omitted because `BRANCH_IN_EX=1` fails 100 MHz timing on Artix-7.)*
- **Vivado 2025.2 `rv32i_soc` @ 10 ns (`0` untimed ports, `16` BRAM tiles):**
  - **`BRANCH_IN_EX=0` (default):** WNS `+0.281 ns` (`102.9 MHz`), `5,135` LUTs / `2,843` FFs, `17 mW` dynamic (vectorless)
  - `BRANCH_IN_EX=1`: WNS `-0.513 ns` (`95.1 MHz`), `5,210` LUTs / `2,839` FFs, `19 mW` dynamic (vectorless)
- **LibreLane Sky130A `rv32i_core_bus` (`20.0 ns`):** DRC/LVS/XOR/hold `0`; `322,948 µm²`, `19,409` cells; TT `+6.047 ns`, SS `-4.757 ns` (`293` vio); `11.483 mW` vectorless @ 50 MHz (NOT full multi-corner signoff) — `evidence/p7/asic_metrics.json`.
- **Systolic array gating caveat:** In the matched SAIF power study (`systolic-array/evidence/p8/`), the ungated array (`GATE=0`) shows the **same** sparsity power drop (`30→10 mW`) as the gated array (`GATE=1`, `32→10 mW`), so gating saving is **not demonstrated**. Post-implementation SDF `timesim` is **not verified** (see `BLOCKED.md`).

## Run Commands
```bash
make test
make archtest
make lockstep
python3 verif/bus_test/run_bus_regression.py
python3 sw/coremark/build_and_run.py
bash verif/mutation/run_mutations.sh
python3 scripts/gen_final_report.py
```
