# RV32I 5-Stage Pipelined Processor

A Verilog-based 32-bit RISC-V processor targeting the **Xilinx Artix-7 FPGA** and **Sky130A (LibreLane / OpenLane 2)**. Implements a classic 5-stage pipeline (`IF`, `ID`, `EX`, `MEM`, `WB`) with data forwarding, load-use hazard interlocking, deferred branch resolution, and targeted ALU operand isolation.

---

## Project Highlights
* **5-stage RV32I Core**: Implements **37 RV32I base integer instructions** (`FENCE`, `ECALL`, and `EBREAK` are **not** implemented and act as NOPs).
* **Self-Checking Verification**: Passes a **58-check suite** (`tests/gen_rv32i_tests.py` + `tb_rv32i_core.v`) in Icarus Verilog in **292 cycles** (all R/I/L/S/B/J/U ops, `x0` immutability, forwarding priority, load-use stall, and simultaneous load-use stall + taken branch redirect).
* **Fixed Critical RTL Bugs**: Aligned `alu` `ALUCtrl` encodings with `control_unit`, fixed dropped branch redirect on simultaneous load-use stall (`.stall(stall && !pc_redirect)`), removed duplicate internal ALU isolation, and split `instr_mem.v` / `data_mem.v` out of `rv32i_core.v`.
* **FPGA Post-Route Timing (Vivado 2025.2, Artix-7 OOC, `10.000 ns` = 100.0 MHz)**: **WNS = `+0.448 ns`**, **WHS = `+0.148 ns`**, **0 failing endpoints** (out of 1,734), **1,050 LUTs** (1.66%), **603 FFs** (0.48%), **19.0 mW** vectorless dynamic power (`no_output_delay = 0`; `no_input_delay = 65` — see `AUDIT_REPORT.md`).
* **Sky130A ASIC Physical Design (LibreLane)**: **DRC/LVS clean; setup timing met at TT and FF, fails at SS** — **0** routing/Magic/KLayout DRC, **0** XOR, **0** LVS, **0** hold violations. Die area **233,125 µm²** (12,943 std cells). Setup WNS: **`+9.070 ns`** at `nom_tt_025C_1v80` (~91.5 MHz), **`-1.544 ns`** at `max_ss_100C_1v60` (~46.4 MHz). Power: **8.053 mW** (`nom_tt`, vectorless).

---

## Synthesis & Implementation Metrics

### FPGA — Vivado 2025.2 (`xc7a100tcsg324-1`, OOC, `10.000 ns` target + `1.5 ns` output delay)
| Metric | Value | Notes |
| :--- | :--- | :--- |
| **Setup Slack (WNS)** | **`+0.448 ns`** | 0 / 1,734 failing endpoints (9.552 ns path) |
| **Hold Slack (WHS)** | **`+0.148 ns`** | 0 / 1,734 failing endpoints |
| **Slice LUTs** | **1,050** (1.66%) | Excludes `instr_mem` / `data_mem` |
| **Slice Registers** | **603** (0.48%) | |
| **Dynamic Power (Vectorless)** | **19.0 mW** | Total: 103 mW, Static: 84 mW |
| **IO Timing Check** | `no_output_delay = 0`, `no_input_delay = 65` | Input delays in OOC XDC need explicit port list |

### ASIC — Sky130A (`sky130_fd_sc_hd`, LibreLane `Classic` flow)
Status: **DRC/LVS clean; setup timing met at TT and FF, fails at SS.** Full details in [`AUDIT_REPORT.md`](AUDIT_REPORT.md) and `asic_sky130/metrics.json`.

| Metric | Value | Notes |
| :--- | :--- | :--- |
| **Routing / Magic DRC / KLayout DRC** | **0 / 0 / 0** | Clean |
| **Magic-vs-KLayout XOR / Netgen LVS** | **0 / 0** | Clean (0 device/net/property diffs) |
| **Die / Core Area** | **233,125 / 216,951 µm²** | 12,943 std cells (56.27% util) |
| **Setup WNS (`nom_tt_025C_1v80`)** | **+9.070 ns** @ 20 ns | ~91.5 MHz typical |
| **Setup WNS (`nom_ff_n40C_1v95`)** | **+11.485 ns** @ 20 ns | ~117.4 MHz fast |
| **Setup WNS (`max_ss_100C_1v60`)** | **-1.544 ns** @ 20 ns | **85** total setup violations (SS corners only) |
| **Hold WNS (`min_ff_n40C_1v95`)** | **+0.108 ns** | **0** hold violations across all 9 corners |
| **DRV Violations (worst corner)** | **2,430** slew / **14** cap / **36** fanout | 455 slew / 1 cap @ `nom_tt` |
| **Total Power (`nom_tt_025C_1v80`)** | **8.053 mW** | Vectorless @ 50 MHz |

---

## Scope & Known Limitations
* No CSRs, exceptions, interrupts, M-extension, C-extension, or AXI4-Lite/APB bus.
* No memory `valid/ready` wait handshake yet (required before AXI/CoreMark).
* `hazard_unit` can insert a false load-use stall when an instruction does not actually read `rs1`/`rs2`.
* `FENCE`, `ECALL`, and `EBREAK` are not implemented (silently ignored).
* Official `riscv-arch-test` (ACT4) / Spike lockstep and CoreMark have **not** been run yet.
* FPGA OOC run excludes instruction/data memories and leaves 65 input ports without `set_input_delay`.

---

## Repository Structure
```text
├── rv32i_core.v           # Synthesizable 5-stage pipeline core
├── instr_mem.v            # Simulation instruction memory
├── data_mem.v             # Simulation data memory (0x0FFC pass/fail sink)
├── tb_rv32i_core.v        # Self-checking testbench ($fatal on failure)
├── tests/gen_rv32i_tests.py # Python RV32I assembler (58 checks -> imem.mem)
├── imem.mem / dmem.mem    # Test program and data memory payloads
├── constraints.xdc        # Vivado constraint (10.000 ns + 1.5 ns output delay)
├── run_vivado.tcl         # Reproducible Vivado 2025.2 OOC script
├── reports/               # Fresh Vivado 2025.2 reports (timing, util, power)
├── asic_sky130/           # LibreLane config.json (fixed dir::../), metrics.json, SDC
├── AUDIT_REPORT.md        # Full factual audit report
└── README.md              # Project documentation
```

## How to Run
```bash
python tests/gen_rv32i_tests.py
iverilog -o sim_rv32i.vvp rv32i_core.v instr_mem.v data_mem.v tb_rv32i_core.v
vvp sim_rv32i.vvp
vivado -mode batch -nojournal -nolog -source run_vivado.tcl
```
