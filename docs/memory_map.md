# SoC Memory Map & Systolic Accelerator Register Spec

## Address Map
| Base Address | Block | Size | Notes |
| :--- | :--- | :--- | :--- |
| `0x8000_0000` | RAM | 64 KB | Dual-port, synchronous, byte-enable (`WSTRB`), BRAM-inferable RAM (instruction and data) |
| `0x1000_0000` | Console register | 4 B (`4 KB` window) | Write-only byte register; brought out as top-level `console_valid` / `console_data[7:0]` ports |
| `0x1000_1000` | Cycle counter (low) | 4 B | Read-only 64-bit cycle counter bits `[31:0]` |
| `0x1000_1004` | Cycle counter (high) | 4 B | Read-only 64-bit cycle counter bits `[63:32]` |
| `0x2000_0000` | Systolic Accelerator (`4x4`, `GATE=1`) | 4 KB | AXI4-Lite slave (`rtl/soc/axi_systolic_wrapper.v`), vendored from `systolic-array@c5ffb21` |

Unmapped addresses return AXI4-Lite `SLVERR` (`2'b10`).

## Systolic Accelerator Registers (offset from `0x2000_0000`)
| Offset | Name | Access | Meaning |
| :--- | :--- | :--- | :--- |
| `0x00` | `CTRL` | W | bit 0 = start (ignored while `busy=1`) |
| `0x04` | `STATUS` | R/W1C | bit 0 = `busy`, bit 1 = `done` (sticky; write `1` to bit 1 to clear) |
| `0x08` | `SHIFT` | RW | bits `[4:0]` = requantize arithmetic right shift (`0..31`; ignored while `busy=1`) |
| `0x0C` | `SKIP_COUNT` | R | zero-gated MAC count |
| `0x10` | `CYCLES` | R | run cycles (`12` for `4x4`, `2*N + K`) |
| `0x40..0x4C` | `A0..A3` | RW | one 4-byte INT8 row of `A` per word (ignored while `busy=1`). Byte `k` of `A[r]` is `A[r][k]`. |
| `0x50..0x5C` | `B0..B3` | RW | one 4-byte INT8 column of `B` per word (ignored while `busy=1`). Byte `k` of `B[c]` is `B[k][c]`. |
| `0x80..0x8C` | `C0..C3` | R | one 4-byte INT8 row of `C` per word. Byte `c` of `C[r]` is `C[r][c]`. |

**Byte packing verification:**
In `systolic_array.v` (vendored from `c5ffb2121837fe3b4cf4f48fa34fb8bb95f6edb1`):
- `act_in_flat = {reg_a[3], reg_a[2], reg_a[1], reg_a[0]}`
  - Row `r`, col `k`: `a_mat[r][k] = act_in[(r*K + k)*8 +: 8]` -> byte `k` (bits `k*8 +: 8`) of `A{r}` (`0x40 + 4*r`).
- `wgt_in_flat = {reg_b[3], reg_b[2], reg_b[1], reg_b[0]}`
  - Col `c`, row `k`: `b_mat[k][c] = wgt_in[(c*K + k)*8 +: 8]` -> byte `k` (bits `k*8 +: 8`) of `B{c}` (`0x50 + 4*c`).
- `c_out_flat = {C3, C2, C1, C0}`
  - Row `r`, col `c`: `C[r][c] = c_out[(r*N + c)*8 +: 8]` -> byte `c` (bits `c*8 +: 8`) of `C{r}` (`0x80 + 4*r`).

Confirmed against `golden_model.py` using a non-symmetric matrix test in P4.

## Operational Notes & Known Behavior
- **`SHIFT` after `done`:** `requant_unit` is driven directly by `reg_shift` before `c_out` is registered on every clock edge. Writing `SHIFT` after `done` (before reading `C0..C3`) will re-requantize the held accumulator and change the `C` values read on the next cycle. Always read `C0..C3` before updating `SHIFT` for the next run.
- **Bus errors:** `axi_lite_imem_master` and `axi_lite_dmem_master` latch `SLVERR`/`DECERR` into sticky top-level flags (`imem_bus_error`, `dmem_bus_error`). The RV32I core does not implement machine-mode traps/CSRs, so it ignores bus errors internally.
- **Pinned tool/repo versions:** `riscv-arch-test` commit `162ce24d5e28c3f289ab9e044f7890c016a85d25`, `coremark` commit `96a71e474305e2ba177bcc5427a46f5429582bc8`, `Verilator 4.038`, `Icarus Verilog 11.0`, `riscv64-unknown-elf-gcc 10.2.0`, `Spike 1.1.1-dev`, `cocotb 1.9.2`, `cocotbext-axi 0.1.24`.
