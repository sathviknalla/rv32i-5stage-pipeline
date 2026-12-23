#!/usr/bin/env python3
"""Build and run CoreMark on rv32i_core_bus (Verilator) for:
  - Both validation seed sets: (0,0,0x66) and (0x3415,0x3415,0x66)
  - FIX_LOAD_USE=0 (baseline false stalls) vs FIX_LOAD_USE=1 (fixed)
Reports CoreMark/MHz (simulation, NOT reportable), CPI, and stall breakdown.
"""
import re
import subprocess
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
EVID = REPO / "evidence" / "step2"
CM_DIR = Path.home() / "tools" / "coremark"
CM_SRCS = [
    CM_DIR / "core_list_join.c",
    CM_DIR / "core_main.c",
    CM_DIR / "core_matrix.c",
    CM_DIR / "core_state.c",
    CM_DIR / "core_util.c",
]
ITERATIONS = 1

def get_tohost(elf: Path) -> int:
    out = subprocess.check_output(["riscv64-unknown-elf-nm", str(elf)], text=True)
    for line in out.splitlines():
        p = line.split()
        if len(p) == 3 and p[2] == "tohost":
            return int(p[0], 16)
    raise RuntimeError("tohost not found")

def build_elf(tmp: Path, s1: str, s2: str, s3: str, tag: str) -> tuple[Path, Path]:
    elf = tmp / f"coremark_{tag}.elf"
    binf = tmp / f"coremark_{tag}.bin"
    cmd = [
        "riscv64-unknown-elf-gcc",
        "-march=rv32i", "-mabi=ilp32", "-O2",
        "-ffreestanding", "-nostdlib", "-static",
        "-Dprintf=ee_printf",
        f"-I{HERE}", f"-I{CM_DIR}",
        f"-DITERATIONS={ITERATIONS}",
        f"-DCOREMARK_SEED1={s1}",
        f"-DCOREMARK_SEED2={s2}",
        f"-DCOREMARK_SEED3={s3}",
        "-T", str(HERE / "link.ld"),
        "-o", str(elf),
        str(HERE / "start.S"),
        str(HERE / "core_portme.c"),
        *[str(s) for s in CM_SRCS],
        "-lgcc",
    ]
    subprocess.run(cmd, check=True)
    subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", str(elf), str(binf)], check=True)
    return elf, binf

def compile_sim(tmp: Path, fix_lu: int) -> Path:
    obj_dir = tmp / f"obj_flu{fix_lu}"
    subprocess.run(
        [
            "verilator", "--cc", "--exe", "--build", "-j", "4",
            "-Wno-WIDTH", "-Wno-UNUSED", "-Wno-UNOPTFLAT", "-Wno-CASEINCOMPLETE",
            "-GRESET_PC=32'h80000000", f"-GFIX_LOAD_USE={fix_lu}",
            "--top-module", "rv32i_core_bus",
            "-Mdir", str(obj_dir),
            str(REPO / "rtl" / "rv32i_core_bus.v"),
            str(REPO / "rv32i_core.v"),
            str(REPO / "verif" / "bus_test" / "sim_bus_main.cpp"),
        ],
        check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    return obj_dir / "Vrv32i_core_bus"

def parse_metrics(stdout: str):
    ticks = re.search(r"Total ticks\s*:\s*(\d+)", stdout)
    bus = re.search(
        r"BUS_DONE (\w+) cycles=(\d+) retired=(\d+) lu_stalls=(\d+) br_flushes=(\d+) imem_waits=(\d+) dmem_waits=(\d+)",
        stdout,
    )
    return (
        int(ticks.group(1)) if ticks else -1,
        bus.group(1) if bus else "ERR",
        int(bus.group(2)) if bus else -1,
        int(bus.group(3)) if bus else -1,
        int(bus.group(4)) if bus else -1,
        int(bus.group(5)) if bus else -1,
        int(bus.group(6)) if bus else -1,
        int(bus.group(7)) if bus else -1,
    )

def main():
    EVID.mkdir(parents=True, exist_ok=True)
    gcc_ver = subprocess.check_output(["riscv64-unknown-elf-gcc", "--version"], text=True).splitlines()[0]
    report_lines = [
        "COREMARK SIMULATION REPORT (NOT REPORTABLE — simulation < 10 s)",
        f"Compiler: {gcc_ver}",
        f"Flags: -march=rv32i -mabi=ilp32 -O2 -ffreestanding -nostdlib -static -lgcc",
        f"Memory: 64 KB RAM @ 0x80000000, 0-wait-state imem/dmem handshake, data size = 2000 B, iterations = {ITERATIONS}",
        "---",
        f"{'Config':<22} | {'Seeds':<18} | {'Status':<6} | {'Timed cyc':>10} | {'CM/MHz':>7} | {'CPI':>6} | {'LU stalls':>9} | {'BR flush':>8}",
        "-" * 108,
    ]
    raw_logs = []

    with tempfile.TemporaryDirectory(prefix="cm_") as td:
        tmp = Path(td)
        sims = {0: compile_sim(tmp, 0), 1: compile_sim(tmp, 1)}
        seed_sets = [
            ("perf", "0x0", "0x0", "0x66"),
            ("val",  "0x3415", "0x3415", "0x66"),
        ]
        for sname, s1, s2, s3 in seed_sets:
            elf, binf = build_elf(tmp, s1, s2, s3, sname)
            tohost = get_tohost(elf)
            for flu in (0, 1):
                res = subprocess.run(
                    [str(sims[flu]), str(binf), "-", f"{tohost:08x}", "50000000", "0", "1"],
                    capture_output=True, text=True, check=True,
                )
                ticks, status, cyc, ret, lu, br, iw, dw = parse_metrics(res.stdout)
                cm_mhz = (ITERATIONS * 1_000_000.0 / ticks) if ticks > 0 else 0.0
                cpi = (cyc / ret) if ret > 0 else 0.0
                line = f"{'FIX_LOAD_USE=' + str(flu):<22} | {s1 + ',' + s2 + ',' + s3:<18} | {status:<6} | {ticks:>10d} | {cm_mhz:>7.4f} | {cpi:>6.3f} | {lu:>9d} | {br:>8d}"
                report_lines.append(line)
                print(line, flush=True)
                raw_logs.append(f"=== {sname} FIX_LOAD_USE={flu} ===\n{res.stdout}\n")

    (EVID / "coremark_summary.txt").write_text("\n".join(report_lines) + "\n", encoding="utf-8")
    (EVID / "coremark_raw.log").write_text("\n".join(raw_logs), encoding="utf-8")
    print("\nSaved evidence/step2/coremark_summary.txt and coremark_raw.log")

if __name__ == "__main__":
    main()
