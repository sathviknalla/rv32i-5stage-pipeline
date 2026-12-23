#!/usr/bin/env python3
"""Instruction-by-instruction Spike vs RTL commit trace comparator."""
import re
import sys
from pathlib import Path

# Example Spike commit log lines:
# core   0: 3 0x80000000 (0x00500093) x1  0x00000005
# core   0: 3 0x80000004 (0x00a12023) mem 0x80000200 0x00000005
# core   0: 3 0x80000008 (0x00010183) x3  0x00000005 mem 0x80000200
RE_SPIKE = re.compile(
    r"core\s+\d+:\s+\d+\s+0x([0-9a-fA-F]+)\s+\(0x([0-9a-fA-F]+)\)(.*)"
)
RE_REG = re.compile(r"\bx(\d+)\s+0x([0-9a-fA-F]+)")
RE_MEM_W = re.compile(r"\bmem\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)")

def parse_spike(path: Path, start_pc: int, tohost_addr: int):
    entries = []
    started = False
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        m = RE_SPIKE.search(line)
        if not m:
            continue
        pc = int(m.group(1), 16)
        instr = int(m.group(2), 16)
        if not started:
            if pc != start_pc:
                continue
            started = True
        rest = m.group(3)
        rd, rd_val = 0, 0
        mr = RE_REG.search(rest)
        if mr:
            rd = int(mr.group(1))
            rd_val = int(mr.group(2), 16) & 0xFFFFFFFF
            if rd == 0:
                rd_val = 0
        mem_addr, mem_wdata, has_mem_w = 0, 0, False
        mm = RE_MEM_W.search(rest)
        if mm:
            mem_addr = int(mm.group(1), 16) & 0xFFFFFFFF
            mem_wdata = int(mm.group(2), 16) & 0xFFFFFFFF
            has_mem_w = True
        entries.append((pc, instr, rd, rd_val, has_mem_w, mem_addr, mem_wdata, line.strip()))
        if has_mem_w and mem_addr == tohost_addr:
            break
    return entries

def parse_rtl(path: Path, tohost_addr: int):
    entries = []
    for line in path.read_text(encoding="ascii").splitlines():
        parts = line.split()
        if len(parts) != 7:
            continue
        pc = int(parts[0], 16)
        instr = int(parts[1], 16)
        rd = int(parts[2])
        rd_val = int(parts[3], 16)
        mem_addr = int(parts[4], 16)
        mem_wdata = int(parts[5], 16)
        mem_wmask = int(parts[6], 16)
        has_mem_w = mem_wmask != 0
        # Mask write data by byte enables to match Spike's store display
        if has_mem_w:
            if mem_wmask in (0x1, 0x2, 0x4, 0x8):
                mem_wdata &= 0xFF
            elif mem_wmask in (0x3, 0xC):
                mem_wdata &= 0xFFFF
        entries.append((pc, instr, rd, rd_val, has_mem_w, mem_addr, mem_wdata, line.strip()))
        if has_mem_w and mem_addr == tohost_addr:
            break
    return entries

def main():
    spike_log = Path(sys.argv[1])
    rtl_log = Path(sys.argv[2])
    tohost_addr = int(sys.argv[3], 16)

    sp = parse_spike(spike_log, 0x80000000, tohost_addr)
    rt = parse_rtl(rtl_log, tohost_addr)

    if not sp or not rt:
        print(f"FAIL: Empty trace (spike={len(sp)}, rtl={len(rt)})")
        sys.exit(1)

    n = min(len(sp), len(rt))
    for i in range(n):
        spc, sin, srd, srdv, shw, sma, smd, sraw = sp[i]
        rpc, rin, rrd, rrdv, rhw, rma, rmd, rraw = rt[i]
        ok = (spc == rpc and sin == rin and srd == rrd and srdv == rrdv and shw == rhw)
        if ok and shw:
            ok = (sma == rma and smd == rmd)
        if not ok:
            print(f"MISMATCH at retired instruction #{i}:")
            print(f"  SPIKE: {sraw}")
            print(f"  RTL  : {rraw}")
            print(f"  parsed SPIKE: pc={spc:08x} ins={sin:08x} rd=x{srd}:{srdv:08x} store={shw} @{sma:08x}={smd:08x}")
            print(f"  parsed RTL  : pc={rpc:08x} ins={rin:08x} rd=x{rrd}:{rrdv:08x} store={rhw} @{rma:08x}={rmd:08x}")
            sys.exit(1)

    if len(sp) != len(rt):
        print(f"FAIL: Trace length mismatch (spike={len(sp)}, rtl={len(rt)})")
        sys.exit(1)

    print(f"LOCKSTEP PASS: {len(rt)} instructions matched exactly vs Spike.")

if __name__ == "__main__":
    main()
