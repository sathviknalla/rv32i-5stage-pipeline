# RV32I 5-Stage Pipelined Processor & AXI4-Lite Systolic SoC

[![CI](https://github.com/sathviknalla/rv32i-5stage-pipeline/actions/workflows/ci.yml/badge.svg)](https://github.com/sathviknalla/rv32i-5stage-pipeline/actions/workflows/ci.yml)

Verilog implementation of a 32-bit RV32I processor (37 instructions; `FENCE`, `ECALL`, `EBREAK` not implemented) with data forwarding, hazard handling, `valid/ready` memory interfaces, internal LSU, parameterized branch resolution (`BRANCH_IN_EX=0/1`, **default `0`** for 100 MHz closure), AXI4-Lite master adapters, and an integrated 4×4 INT8 systolic array accelerator SoC.

See [FINAL_REPORT.md](FINAL_REPORT.md) (auto-generated from raw logs) and [BLOCKED.md](BLOCKED.md) (every skipped, blocked, or changed item).

---

## Architecture Diagrams

### 1. SoC Top-Level (`rtl/soc/rv32i_soc.v`)
```mermaid
flowchart LR
    subgraph SOC["rv32i_soc (Artix-7 xc7a100tcsg324-1 · 100 MHz · 16 BRAM tiles)"]
        CORE["rv32i_core_bus\n5-stage RV32I + LSU\nFIX_LOAD_USE=1\nBRANCH_IN_EX=0 (default)"]
        IM["axi_lite_imem_master\n(RO, 1 outstanding)"]
        DM["axi_lite_dmem_master\n(R/W, 1 outstanding)"]
        BRAM["bram_64k\n64 KB True Dual-Port\n0x8000_0000"]
        MUX["AXI4-Lite\nAddress Decoder\n(SLVERR on unmapped)"]
        CON["Console Reg (WO)\n0x1000_0000"]
        CNT["64-bit Cycle Counter\n0x1000_1000 / 1004"]
        SA["axi_systolic_wrapper\n4x4 INT8 Array\n0x2000_0000"]
    end

    CORE -- "imem valid/ready" --> IM
    IM -- "AXI4-Lite AR/R" --> BRAM
    CORE -- "dmem valid/ready" --> DM
    DM -- "AXI4-Lite AW/W/B/AR/R" --> MUX
    MUX -- "Port B (byte-en)" --> BRAM
    MUX --> CON
    MUX --> CNT
    MUX -- "AXI4-Lite" --> SA
    CON --> OUT1(["console_valid / console_data[7:0]"])
    IM -.-> ERR1(["imem_bus_error"])
    DM -.-> ERR2(["dmem_bus_error"])
```

### 2. Core Pipeline (`rtl/rv32i_core_bus.v`)
```mermaid
flowchart LR
    subgraph IF["IF"]
        PC["pc_reg\n(RESET_PC)"]
    end
    subgraph ID["ID"]
        IFID["IF/ID"]
        RF["reg_file\n32×32 (x0=0)"]
        CU["control_unit\n+ imm_gen"]
        HDU["Load-Use\nHazard Unit\n(FIX_LOAD_USE)"]
    end
    subgraph EX["EX"]
        IDEX["ID/EX"]
        FWD["forward_unit\n(EX/MEM, MEM/WB)"]
        ALU["alu\n(operand iso on\nnon-ALU/bubbles)"]
        BR["branch_resolve\n(BRANCH_IN_EX=1)"]
    end
    subgraph MEM["MEM"]
        EXMEM["EX/MEM"]
        LSU["Internal LSU\n(byte/half shift,\nsign/zero ext)"]
        BRM["Branch Redirect\n(BRANCH_IN_EX=0\ndefault)"]
    end
    subgraph WB["WB"]
        MEMWB["MEM/WB"]
        WBMUX["wb_mux\n+ commit trace"]
    end

    PC --> IFID --> RF --> IDEX --> ALU --> EXMEM --> LSU --> MEMWB --> WBMUX
    IFID --> CU --> IDEX
    HDU -. "stall + bubble" .-> PC
    HDU -.-> IFID
    HDU -.-> IDEX
    FWD --> ALU
    ALU --> BR
    EXMEM -. "fwd" .-> FWD
    MEMWB -. "fwd" .-> FWD
    WBMUX -. "rd_data" .-> RF
    BRM -. "flush + redirect" .-> PC
```

### 3. Accelerator Wrapper (`rtl/soc/axi_systolic_wrapper.v`)
```mermaid
flowchart LR
    AXI(["AXI4-Lite\nAW/W/B/AR/R"]) --> LATCH["Independent AW/W\nLatches + WSTRB\n(RVALID strictly\nafter AR handshake)"]
    LATCH --> REGS["Reg Bank (SLVERR unmapped)\n0x00 CTRL · 0x04 STATUS (W1C)\n0x08 SHIFT · 0x0C SKIP · 0x10 CYCLES\n0x40..4C A0-A3 · 0x50..5C B0-B3\n0x80..8C C0-C3"]
    REGS --> FSM["busy / done_sticky\n(ignores writes while busy;\nsa_done set wins over W1C)"]
    FSM --> SA["systolic_array\n(vendored @ c5ffb21\n4×4, GATE=1, 12 cyc)"]
    SA -- "c_out, skip, cycles, done" --> REGS
```

### 4. Verification Flow
```mermaid
flowchart TB
    RTL["rv32i_core_bus + AXI4-Lite Masters\n(rv32i_axi_wrap.v)"]
    DIR["Directed 58-check\n+ Branch-in-EX Hazards"]
    ACT["Official ACT4 rv32i/I\n38/38 (I-fence-00 skipped)"]
    LOCK["Spike Lockstep\n500 seeds (140,309 insns)"]
    COCO["cocotb 1.9.2 + cocotbext-axi\n11,000 random txns"]
    WRAP["tb_axi_systolic_p4\n4,076 checks · 1,000 mats"]
    SOC["rv32i_soc C Demo + CoreMark\n1,000 mats · 0 mismatches"]

    RTL --> DIR
    RTL --> ACT
    RTL --> LOCK
    RTL --> COCO
    RTL --> WRAP
    RTL --> SOC
    ACT <--> SPIKE(["Spike 1.1.1-dev"])
    LOCK <--> SPIKE
```

---

## Memory Map
Full register specification in [docs/memory_map.md](docs/memory_map.md).

| Address | Size | Block | Access / Notes |
| :--- | :--- | :--- | :--- |
| `0x8000_0000` | 64 KB | `bram_64k` | Dual-port synchronous byte-enable RAM (IMEM + DMEM) |
| `0x1000_0000` | 4 B | Console Register | Write-only byte output (`console_valid` / `console_data[7:0]`) |
| `0x1000_1000` / `0x1000_1004` | 8 B | Cycle Counter | Read-only 64-bit cycle counter (low / high) |
| `0x2000_0000` | 4 KB | Systolic Accelerator | AXI4-Lite slave (`4×4` INT8, vendored from `systolic-array@c5ffb21`) |
| *Other* | — | Unmapped | Returns `SLVERR` (`2'b10`); core ignores bus errors (no CSR/trap unit) |

---

## Verified Results (all traced to `evidence/`)

| Category | Result | Evidence | Label |
| :--- | :--- | :--- | :--- |
| Directed 58-check (`rv32i_core`) | `58/58 PASS` (`292` cyc) | `evidence/axi_path/old_core_recheck.log` | Simulation |
| Directed 58-check (AXI, `BEX=0` / `1`) | `PASS` (`2,066` / `2,010` cyc, `0` proto errs) | `evidence/axi_path/axi_path_all.log` | Simulation |
| Branch-in-EX hazards (`BEX=0` / `1`) | `PASS` (`MAX_DELAY=3`) | `evidence/p2/directed_branch_ex.txt` | Simulation |
| Mutation checks (`.stall(stall)`, `SRA→SRL`) | Both caught by directed TB & lockstep | `evidence/p1/mutations.log` | Simulation |
| Official ACT4 `rv32i/I` (AXI, `BEX=0` / `1`) | `38/38 PASS` (`I-fence-00` skipped, `9,706` words) | `evidence/axi_path/axi_path_all.log` | Simulation (Spike ref) |
| Spike lockstep (AXI, `BEX=0` / `1`) | `500/500 PASS` (`140,309` insns, `0` mismatches) | `evidence/axi_path/axi_path_all.log` | Simulation |
| Functional coverage bins (AXI, `BEX=0` / `1`) | `57/57` custom bins hit (`100.00%`) | `evidence/axi_path/coverage_bex*.txt` | Simulation |
| AXI4-Lite masters (`cocotb 1.9.2` + `cocotbext-axi`) | `11,000` random txns (`0` errs) | `evidence/p3/` | Simulation |
| AXI4-Lite 4×4 systolic wrapper | `4,076` checks, `1,000` mats (`0` proto errs) | `evidence/p4/axi_systolic_p4.log` | Simulation |
| CoreMark zero-wait (`BEX=0` default, `0,0,0x66`) | `0.8176` CM/MHz, CPI `1.6446` (`1,223,111` cyc) | `evidence/p2/p2_regression_coremark.log` | Sim, NOT reportable |
| CoreMark AXI SoC (`BEX=0` default, `0,0,0x66`) | `0.1631` CM/MHz, CPI `8.2467` (`6,130,883` ticks) | `evidence/axi_path/coremark_axi_bex0.log` | Sim, NOT reportable |
| SoC 1,000-matrix demo (`BEX=0` default) | `0` mismatches; SW `27,253,925` vs HW `842,000` cyc (**~30×**; `32.36×` measured) | `evidence/axi_path/soc_demo_bex0.log` | Sim, no hw multiplier |
| **Vivado 2025.2 `rv32i_soc` @ 10 ns (`BEX=0`)** | **WNS `+0.281 ns`** (`0/9,192` fail), WHS `+0.098 ns`, `0` untimed, `5,135` LUT / `2,843` FF / `16` BRAM, `17 mW` dyn | `evidence/p7/soc_bex0_*.rpt` | Post-route OOC, vectorless |
| **Sky130A `rv32i_core_bus` (`20.0 ns`)** | DRC/LVS/XOR/hold `0`; `0.323 mm²`, `19,409` cells; TT `+6.047 ns`, SS `-4.757 ns` (`293` vio), `11.483 mW` | `evidence/p7/asic_metrics.json` | Post-route GDSII, NOT signoff |

---

## Honest Disclosures
- **Not implemented:** `FENCE`, `ECALL`, `EBREAK` (`I-fence-00` skipped); hardware multiply/divide (`M` extension); machine-mode traps/CSRs.
- **CoreMark:** Single-iteration simulation runs (< 10 s), **not reportable**.
- **Reference model:** `Spike 1.1.1-dev` used for ACT4/lockstep (`Sail` not installed).
- **Sky130A ASIC:** DRC/LVS/XOR/hold clean, **fails slow-corner (SS) setup** with slew/cap/fanout DRV violations — **not** full multi-corner signoff.
- **Systolic array gating:** In the matched SAIF power study (`systolic-array/evidence/p8/`), the ungated array (`GATE=0`: `30→10 mW`) shows the **same** sparsity power drop as `GATE=1` (`32→10 mW`), so gating saving is **not demonstrated**. Post-implementation SDF `timesim` is **not verified** (see [BLOCKED.md](BLOCKED.md)).

---

## Reproduce
```bash
# Directed, ACT4, and 100-seed lockstep (old core)
make test && make archtest && make lockstep

# Directed + branch-in-EX + 500-seed lockstep + 38 ACT4 through AXI (BEX=0 and 1)
bash verif/axi_path/run_axi_path.sh 500 "0 1"

# SoC 1,000-matrix demo + AXI CoreMark (BRANCH_IN_EX=0)
bash verif/soc_test/run_soc_demo.sh 0

# Mutation tests (both injected bugs must fail)
bash verif/mutation/run_mutations.sh

# Regenerate FINAL_REPORT.md from raw logs
python3 scripts/gen_final_report.py
```
