# RV32I 5-Stage Pipelined Processor

A Verilog-based 32-bit RISC-V processor targeting the **Xilinx Artix-7 FPGA**. Implements a classic 5-stage pipeline (`IF`, `ID`, `EX`, `MEM`, `WB`) with data forwarding, load-use hazard interlocking, deferred branch resolution, and targeted ALU operand isolation.

---

## Project Highlights
* **5-stage RV32I Pipeline**: Implements **37 RV32I base integer instructions** (excluding `FENCE`, `ECALL`, and `EBREAK`) with MEM/WB forwarding and 1-cycle load-use hazard stalling.
* **Verified Correctness**: Passes a **58-check self-checking RV32I verification suite** (`tests/gen_rv32i_tests.py` + `tb_rv32i_core.v`) in Icarus Verilog in **292 cycles**, covering all 10 R-type, 9 I-type ALU, 5 Load, 3 Store, 6 Branch (taken & not-taken), `JAL`, `JALR`, `LUI`, `AUIPC`, `x0` immutability, forwarding priority, load-use stalls, and simultaneous load-use stall + taken branch redirect.
* **Fixed Critical Pipeline Bugs**:
  * Aligned `alu` `ALUCtrl` case encodings with `control_unit` (previously only `ADD` matched).
  * Fixed lost branch redirect on simultaneous load-use stall (`pc_reg` stall input changed to `stall && !pc_redirect`).
  * Removed duplicate operand isolation inside `alu` (external `alu_in_a`/`alu_in_b` isolation already handles it).
  * Separated `instr_mem.v` and `data_mem.v` out of `rv32i_core.v` so the core RTL is cleanly synthesizable.
* **Timing Closure (Vivado 2025.2, Artix-7)**: Post-route **WNS = +1.002 ns** (`TNS = 0.000 ns`), **WHS = +0.127 ns** (`THS = 0.000 ns`) against an 11.000 ns (**90.9 MHz**) clock constraint (**~100.0 MHz** effective Fmax based on 9.998 ns critical path).
* **Compact Footprint & Power**: **1,043 Slice LUTs** (1.65%), **603 Slice Registers** (0.48%), and **17.0 mW** vectorless dynamic power estimate (post-route OOC).

---

## Architecture & Pipeline Diagram

```mermaid
flowchart LR
    subgraph IF [Fetch]
        PC[PC Reg] --> IM[Instr Mem]
    end
    subgraph ID [Decode]
        RF[Reg File]
        IG[Imm Gen]
    end
    subgraph EX [Execute]
        MUX[Fwd Mux] --> ALU[ALU]
    end
    subgraph MEM [Memory]
        DM[Data Mem]
        BR[Branch Logic]
    end
    subgraph WB [Writeback]
        WMUX[WB Mux]
    end

    IM -- IF/ID --> RF
    RF -- ID/EX --> MUX
    ALU -- EX/MEM --> DM
    ALU -- EX/MEM --> BR
    DM -- MEM/WB --> WMUX
    WMUX -- Write Data --> RF

    MEM -. Fwd Data .-> MUX
    WB -. Fwd Data .-> MUX
    BR -. PC Redirect .-> PC
```

### Architectural Features
* **Data Forwarding (Bypassing)**: Routes results from `MEM` or `WB` back to `EX`, with `MEM` taking priority on double hazards.
* **Load-Use Interlocking**: Detects `lw`-to-use dependencies and inserts a 1-cycle bubble while allowing `pc_redirect` to override `stall`.
* **Deferred Branch Resolution**: Evaluates branch redirect in `MEM` stage (3-cycle flush penalty on taken branches) to break the `EX`-stage critical path.
* **Operand Isolation**: Clamps ALU inputs to `0` via `alu_en` during `LUI`, `AUIPC`, `JAL`, and pipeline bubbles (not memory operations, which use the ALU for address generation).

---

## Synthesis & Implementation Metrics
Synthesized and implemented Out-Of-Context (OOC) using **Vivado 2025.2** on Xilinx Artix-7 (`xc7a100tcsg324-1`). All fresh `.rpt` files are in `reports/`.

| Metric | Post-Synth (`timing.rpt`) | Post-Route (`timing_impl.rpt` / `util_impl.rpt` / `power_impl.rpt`) | Target Constraint |
| :--- | :--- | :--- | :--- |
| **Target Clock** | 90.91 MHz (11.000 ns) | 90.91 MHz (11.000 ns) | `constraints.xdc` |
| **Setup Slack (WNS)** | +1.872 ns | +1.002 ns (9.998 ns path, **~100.0 MHz** Fmax) | 0 failing endpoints |
| **Hold Slack (WHS)** | +0.266 ns | +0.127 ns | 0 failing endpoints |
| **Slice LUTs** | — | 1,043 (1.65%) | `xc7a100tcsg324-1` |
| **Slice Registers** | — | 603 (0.48%) | `xc7a100tcsg324-1` |
| **Dynamic Power (Vectorless)** | — | 17.0 mW (Total: 101 mW, Static: 84 mW) | OOC estimate |

---

## ASIC Physical Design (Sky130A, LibreLane / OpenLane 2)
Full RTL-to-GDSII signoff completed using **LibreLane** (Yosys `0.62`, OpenROAD `dcf36133a`, Magic, Netgen, KLayout `0.30.7`) on **Sky130A (`sky130_fd_sc_hd`)**. Full audit details in [`AUDIT_REPORT.md`](AUDIT_REPORT.md) and raw metrics in `asic_sky130/`.

| Metric | Result | Notes |
| :--- | :--- | :--- |
| **Routing / Magic DRC / KLayout DRC** | **0 / 0 / 0** | PASS |
| **Magic-vs-KLayout XOR / Netgen LVS** | **0 / 0** | PASS (0 device/net/property diffs) |
| **Die / Core Area** | **233,125 µm²** / **216,951 µm²** | 12,943 std cells (56.27% util) |
| **Setup WNS (`nom_tt_025C_1v80`)** | **+9.070 ns** @ 20 ns | **~91.5 MHz** typical |
| **Setup WNS (`max_ss_100C_1v60`)** | **-1.544 ns** @ 20 ns | **~46.4 MHz** worst-case SS |
| **Hold WNS (`min_ff_n40C_1v95`)** | **+0.108 ns** | **0** hold violations across all 9 corners |
| **Total Power (`nom_tt_025C_1v80`)** | **8.053 mW** | 5.745 mW internal, 2.308 mW switching, 228.9 nW leakage (vectorless) |
| **GDSII** | `rv32i_core.gds` (18.16 MB) | SHA256: `1cf0731252e32a54...6a5029a` |

---

## Scope & Known Limitations
* **No CSRs / Exceptions / Interrupts**
* **No M-extension or C-extension**
* **No `FENCE`, `ECALL`, `EBREAK`** (37 of 40 RV32I instructions implemented and tested)
* **No official `riscv-arch-test` / Spike lockstep run yet** (verified via custom 58-check self-checking suite generated by `tests/gen_rv32i_tests.py`)
* **Vectorless power estimate** (not SAIF-annotated against a benchmark workload)

---

## Repository Structure
```text
├── rv32i_core.v          # Synthesizable 5-stage pipeline core
├── instr_mem.v           # Simulation instruction memory
├── data_mem.v            # Simulation data memory (with 0x0FFC test-pass sink)
├── tb_rv32i_core.v       # Self-checking testbench (fails via $fatal on mismatch)
├── tests/
│   └── gen_rv32i_tests.py # Python RV32I assembler generating the 58-check imem.mem
├── imem.mem              # Generated 279-instruction verification payload
├── dmem.mem              # Initial data memory payload
├── constraints.xdc       # Vivado timing constraint (11.000 ns / 90.9 MHz)
├── run_vivado.tcl        # Reproducible Vivado OOC synth + impl + report script
├── reports/              # Fresh Vivado 2025.2 reports (timing, util, power)
└── README.md             # Project documentation
```

## How to Run & Simulate
```bash
# Regenerate self-checking RV32I test program
python tests/gen_rv32i_tests.py

# Compile and simulate with Icarus Verilog
iverilog -o sim_rv32i.vvp rv32i_core.v instr_mem.v data_mem.v tb_rv32i_core.v
vvp sim_rv32i.vvp

# Re-run Vivado OOC synthesis & implementation
vivado -mode batch -nojournal -nolog -source run_vivado.tcl
```
