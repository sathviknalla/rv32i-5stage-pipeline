# RV32I 5-Stage Pipelined Processor & AXI4-Lite Systolic SoC

Verilog implementation of a 32-bit RV32I (37 instructions; `FENCE`, `ECALL`, `EBREAK` not implemented) 5-stage pipelined processor with full data forwarding, hazard handling, valid/ready memory handshake, internal LSU, parameterized branch resolution (`BRANCH_IN_EX=0/1`), AXI4-Lite master adapters, and an integrated 4x4 INT8 zero-gating systolic array accelerator SoC.

See [FINAL_REPORT.md](FINAL_REPORT.md) for the complete evidence table and [BLOCKED.md](BLOCKED.md) for known limitations.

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
|  | (default: 1)          |---->| axi_lite_dmem_m  |---> Interconnect |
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

## Key Results (all traced to raw logs)
- **Directed suite:** `58/58 PASS` on `rv32i_core` (`292` cyc) and `rv32i_core_bus` (`FIX_LOAD_USE=0/1`, `BRANCH_IN_EX=0/1`, random 0..3 cyc delays) — `evidence/p0/`, `evidence/p1/`, `evidence/p2/`.
- **Mutation checks:** `.stall(stall)` and `SRA -> SRL` both caught by directed TB and Spike lockstep — `evidence/p1/mutations.log`.
- **Official ACT4 `tests/rv32i/I/` (Spike 1.1.1-dev ref):** `38/38 PASS` (`I-fence-00` skipped), `9,706` signature words — `evidence/p6/p6_lockstep_act4_cov.log`.
- **Spike lockstep (500 seeds, random 0..3 cyc delays):** `500/500 PASS`, `140,309` instructions matched, `0` mismatches — `evidence/p6/p6_lockstep_act4_cov.log`.
- **Functional RTL coverage:** `57/57` reachable bins hit (`100.00%`, `0` holes) — `evidence/p6/coverage_report.txt`.
- **CoreMark (simulation, NOT reportable, 1 iter, `0,0,0x66`):**
  - Zero-wait `BRANCH_IN_EX=0`: `0.8176` CM/MHz, CPI `1.6446`, `1,223,111` cyc
  - Zero-wait `BRANCH_IN_EX=1`: `0.9353` CM/MHz, CPI `1.4387`, `1,069,218` cyc
  - AXI4-Lite SoC `BRANCH_IN_EX=1`: `0.1865` CM/MHz, CPI `7.2174`, `5,361,418` cyc
- **AXI4-Lite master adapters (`cocotb 1.9.2` + `cocotbext-axi 0.1.24`):** `11,000` random txns (`5,500` IMEM + `5,500` DMEM), `0` mismatches, `0` protocol violations — `evidence/p3/`.
- **AXI4-Lite 4x4 systolic wrapper:** `4,076` checks PASS, `1,000` random signed matrices, `0` fails, `0` protocol errors — `evidence/p4/`.
- **SoC 1,000-matrix demo (RV32I SW without M ext vs HW end-to-end incl. MMIO & polling):** `0` mismatches; SW `23,588,565` cyc vs HW `801,000` cyc (**`29.45x` speedup**; raw systolic `12` cyc) — `evidence/p5/soc_demo_1000.log`.
- **Vivado 2025.2 `rv32i_soc` @ 10 ns (`0` untimed ports, `16` BRAM tiles):**
  - `BRANCH_IN_EX=0`: WNS `+0.203 ns` (`102.1 MHz`), `5,144` LUTs / `2,843` FFs, `17 mW` dynamic (vectorless)
  - `BRANCH_IN_EX=1`: WNS `-0.513 ns` (`95.1 MHz`), `5,210` LUTs / `2,839` FFs, `19 mW` dynamic (vectorless)
- **LibreLane Sky130A `rv32i_core_bus` (`20.0 ns`):** DRC/LVS/XOR/hold `0`; `322,948 µm²`, `19,409` cells; TT `+6.047 ns`, SS `-4.757 ns` (`293` vio); `11.483 mW` vectorless @ 50 MHz (NOT full multi-corner signoff) — `evidence/p7/asic_metrics.json`.
- **Old-core baseline (`rv32i_core.v`, no `valid/ready` or LSU):** `1,050` LUTs, `603` FFs, WNS `+0.448 ns` @ 10 ns (`100 MHz`), `19.0 mW` vectorless dynamic.

## Run Commands
```bash
make test
make archtest
make lockstep
python3 verif/bus_test/run_bus_regression.py
python3 sw/coremark/build_and_run.py
bash verif/mutation/run_mutations.sh
```
