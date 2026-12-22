#!/usr/bin/env python3
"""Generate self-checking RV32I instruction memory (imem.mem) covering all 37
implemented base instructions (RV32I excluding FENCE, ECALL, EBREAK),
forwarding hazards, load-use stalls, and simultaneous load-use + branch redirect.

Protocol with tb_rv32i_core.v:
  Write 1 to 0x0000_0FFC ONLY if every test passes.
  Write (test_id << 1) (>= 2) to 0x0000_0FFC on the first failure.
"""
from pathlib import Path

def mask32(x): return x & 0xFFFFFFFF

def enc_r(funct7, rs2, rs1, funct3, rd, opcode=0x33):
    return ((funct7 & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | opcode

def enc_i(imm, rs1, funct3, rd, opcode=0x13):
    return ((imm & 0xFFF) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((rd & 0x1F) << 7) | opcode

def enc_s(imm, rs2, rs1, funct3, opcode=0x23):
    imm &= 0xFFF
    return (((imm >> 5) & 0x7F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | ((imm & 0x1F) << 7) | opcode

def enc_b(imm, rs2, rs1, funct3, opcode=0x63):
    imm &= 0x1FFF
    return (((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3F) << 25) | ((rs2 & 0x1F) << 20) | ((rs1 & 0x1F) << 15) | ((funct3 & 0x7) << 12) | (((imm >> 1) & 0xF) << 8) | (((imm >> 11) & 1) << 7) | opcode

def enc_u(imm20, rd, opcode):
    return ((imm20 & 0xFFFFF) << 12) | ((rd & 0x1F) << 7) | opcode

def enc_j(imm, rd, opcode=0x6F):
    imm &= 0x1FFFFF
    return (((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3FF) << 21) | (((imm >> 11) & 1) << 20) | (((imm >> 12) & 0xFF) << 12) | ((rd & 0x1F) << 7) | opcode

class Asm:
    def __init__(self):
        self.insns = []
        self.labels = {}
        self.fixups = []

    def pc(self):
        return len(self.insns) * 4

    def label(self, name):
        self.labels[name] = self.pc()

    def emit(self, word):
        self.insns.append(mask32(word))

    def addi(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 0, rd, 0x13))
    def slti(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 2, rd, 0x13))
    def sltiu(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 3, rd, 0x13))
    def xori(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 4, rd, 0x13))
    def ori(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 6, rd, 0x13))
    def andi(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 7, rd, 0x13))
    def slli(self, rd, rs1, sh): self.emit(enc_i(sh & 0x1F, rs1, 1, rd, 0x13))
    def srli(self, rd, rs1, sh): self.emit(enc_i(sh & 0x1F, rs1, 5, rd, 0x13))
    def srai(self, rd, rs1, sh): self.emit(enc_i(0x400 | (sh & 0x1F), rs1, 5, rd, 0x13))
    def nop(self): self.addi(0, 0, 0)

    def add(self, rd, rs1, rs2): self.emit(enc_r(0x00, rs2, rs1, 0, rd))
    def sub(self, rd, rs1, rs2): self.emit(enc_r(0x20, rs2, rs1, 0, rd))
    def sll(self, rd, rs1, rs2): self.emit(enc_r(0x00, rs2, rs1, 1, rd))
    def slt(self, rd, rs1, rs2): self.emit(enc_r(0x00, rs2, rs1, 2, rd))
    def sltu(self, rd, rs1, rs2): self.emit(enc_r(0x00, rs2, rs1, 3, rd))
    def xor(self, rd, rs1, rs2): self.emit(enc_r(0x00, rs2, rs1, 4, rd))
    def srl(self, rd, rs1, rs2): self.emit(enc_r(0x00, rs2, rs1, 5, rd))
    def sra(self, rd, rs1, rs2): self.emit(enc_r(0x20, rs2, rs1, 5, rd))
    def or_(self, rd, rs1, rs2): self.emit(enc_r(0x00, rs2, rs1, 6, rd))
    def and_(self, rd, rs1, rs2): self.emit(enc_r(0x00, rs2, rs1, 7, rd))

    def lb(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 0, rd, 0x03))
    def lh(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 1, rd, 0x03))
    def lw(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 2, rd, 0x03))
    def lbu(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 4, rd, 0x03))
    def lhu(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 5, rd, 0x03))

    def sb(self, rs2, rs1, imm): self.emit(enc_s(imm, rs2, rs1, 0))
    def sh(self, rs2, rs1, imm): self.emit(enc_s(imm, rs2, rs1, 1))
    def sw(self, rs2, rs1, imm): self.emit(enc_s(imm, rs2, rs1, 2))

    def lui(self, rd, imm20): self.emit(enc_u(imm20, rd, 0x37))
    def auipc(self, rd, imm20): self.emit(enc_u(imm20, rd, 0x17))
    def jalr(self, rd, rs1, imm): self.emit(enc_i(imm, rs1, 0, rd, 0x67))

    def _branch(self, rs1, rs2, funct3, target):
        self.fixups.append(("B", len(self.insns), rs1, rs2, funct3, target))
        self.insns.append(0)

    def beq(self, rs1, rs2, target): self._branch(rs1, rs2, 0, target)
    def bne(self, rs1, rs2, target): self._branch(rs1, rs2, 1, target)
    def blt(self, rs1, rs2, target): self._branch(rs1, rs2, 4, target)
    def bge(self, rs1, rs2, target): self._branch(rs1, rs2, 5, target)
    def bltu(self, rs1, rs2, target): self._branch(rs1, rs2, 6, target)
    def bgeu(self, rs1, rs2, target): self._branch(rs1, rs2, 7, target)

    def jal(self, rd, target):
        self.fixups.append(("J", len(self.insns), rd, target))
        self.insns.append(0)

    def li(self, rd, val):
        val = mask32(val)
        upper = (val + 0x800) >> 12
        lower = val - (upper << 12)
        if upper & 0xFFFFF == 0:
            self.addi(rd, 0, lower)
        else:
            self.lui(rd, upper & 0xFFFFF)
            if lower != 0:
                self.addi(rd, rd, lower)

    def finalize(self):
        for fx in self.fixups:
            if fx[0] == "B":
                _, idx, rs1, rs2, f3, target = fx
                off = self.labels[target] - idx * 4
                self.insns[idx] = mask32(enc_b(off, rs2, rs1, f3))
            elif fx[0] == "J":
                _, idx, rd, target = fx
                off = self.labels[target] - idx * 4
                self.insns[idx] = mask32(enc_j(off, rd))
        return self.insns

def build():
    a = Asm()
    # x31 = test_id register (gp), x30 = expected value, x29 = scratch
    def check_reg(test_id, reg, expected):
        a.addi(31, 0, test_id)
        a.li(30, expected)
        a.bne(reg, 30, "fail")

    # 1. R-type tests (all 10)
    a.li(1, 0x0000_0005)
    a.li(2, 0x0000_000A)
    a.li(3, -5)            # 0xFFFF_FFFB
    a.li(4, 0x8000_0000)   # INT32_MIN

    a.add(5, 1, 2);        check_reg(1, 5, 15)
    a.sub(5, 2, 1);        check_reg(2, 5, 5)
    a.sub(5, 1, 2);        check_reg(3, 5, -5)
    a.sll(5, 1, 2);        check_reg(4, 5, 5 << 10)
    a.slt(5, 3, 1);        check_reg(5, 5, 1)
    a.slt(5, 1, 3);        check_reg(6, 5, 0)
    a.sltu(5, 3, 1);       check_reg(7, 5, 0)
    a.sltu(5, 1, 3);       check_reg(8, 5, 1)
    a.xor(5, 1, 2);        check_reg(9, 5, 15)
    a.srl(5, 4, 1);        check_reg(10, 5, 0x0400_0000)
    a.sra(5, 4, 1);        check_reg(11, 5, 0xFC00_0000)
    a.or_(5, 1, 2);        check_reg(12, 5, 15)
    a.and_(5, 1, 2);       check_reg(13, 5, 0)
    a.li(6, 0x0F0F_00AA)
    a.li(7, 0x00FF_0F0F)
    a.and_(5, 6, 7);       check_reg(14, 5, 0x000F_000A)
    a.or_(5, 6, 7);        check_reg(15, 5, 0x0FFF_0FAF)
    a.xor(5, 6, 7);        check_reg(16, 5, 0x0FF0_0FA5)

    # 2. x0 immutability
    a.addi(0, 1, 123)
    a.add(5, 0, 0);        check_reg(17, 5, 0)

    # 3. I-type ALU tests (all 9)
    a.addi(5, 1, -10);     check_reg(18, 5, -5)
    a.slti(5, 3, 0);       check_reg(19, 5, 1)
    a.slti(5, 1, 0);       check_reg(20, 5, 0)
    a.sltiu(5, 3, 1);      check_reg(21, 5, 0)
    a.sltiu(5, 1, 10);     check_reg(22, 5, 1)
    a.xori(5, 1, 0x0F);    check_reg(23, 5, 10)
    a.ori(5, 1, 0x10);     check_reg(24, 5, 0x15)
    a.andi(5, 6, 0x0FF);   check_reg(25, 5, 0xAA)
    a.slli(5, 1, 4);       check_reg(26, 5, 80)
    a.srli(5, 4, 4);       check_reg(27, 5, 0x0800_0000)
    a.srai(5, 4, 4);       check_reg(28, 5, 0xF800_0000)

    # 4. LUI & AUIPC
    a.lui(5, 0x12345);     check_reg(29, 5, 0x1234_5000)
    auipc_pc = a.pc()
    a.auipc(5, 0x00010);   check_reg(30, 5, auipc_pc + 0x0001_0000)

    # 5. Stores & Loads (SW, SH, SB, LW, LH, LHU, LB, LBU) at base 0x100
    a.li(10, 0x100)
    a.li(11, 0xDEADBEEF)
    a.sw(11, 10, 0)
    a.lw(5, 10, 0);        check_reg(31, 5, 0xDEADBEEF)
    a.lh(5, 10, 0);        check_reg(32, 5, 0xFFFFBEEF)
    a.lh(5, 10, 2);        check_reg(33, 5, 0xFFFFDEAD)
    a.lhu(5, 10, 0);       check_reg(34, 5, 0x0000BEEF)
    a.lhu(5, 10, 2);       check_reg(35, 5, 0x0000DEAD)
    a.lb(5, 10, 0);        check_reg(36, 5, 0xFFFFFFEF)
    a.lb(5, 10, 1);        check_reg(37, 5, 0xFFFFFFBE)
    a.lb(5, 10, 2);        check_reg(38, 5, 0xFFFFFFAD)
    a.lb(5, 10, 3);        check_reg(39, 5, 0xFFFFFFDE)
    a.lbu(5, 10, 0);       check_reg(40, 5, 0x000000EF)
    a.lbu(5, 10, 3);       check_reg(41, 5, 0x000000DE)

    a.li(12, 0x0000_005A)
    a.sb(12, 10, 5)
    a.lbu(5, 10, 5);       check_reg(42, 5, 0x5A)
    a.li(12, 0x0000_8234)
    a.sh(12, 10, 10)
    a.lh(5, 10, 10);       check_reg(43, 5, 0xFFFF8234)
    a.lhu(5, 10, 10);      check_reg(44, 5, 0x00008234)

    # 6. Branches (all 6, taken and not-taken)
    a.addi(31, 0, 45)
    a.beq(1, 2, "fail")    # not taken
    a.beq(1, 1, "b_ok1")   # taken
    a.jal(0, "fail")
    a.label("b_ok1")

    a.addi(31, 0, 46)
    a.bne(1, 1, "fail")    # not taken
    a.bne(1, 2, "b_ok2")   # taken
    a.jal(0, "fail")
    a.label("b_ok2")

    a.addi(31, 0, 47)
    a.blt(1, 3, "fail")    # 5 < -5 false
    a.blt(3, 1, "b_ok3")   # -5 < 5 true
    a.jal(0, "fail")
    a.label("b_ok3")

    a.addi(31, 0, 48)
    a.bge(3, 1, "fail")    # -5 >= 5 false
    a.bge(1, 3, "b_ok4")   # 5 >= -5 true
    a.jal(0, "fail")
    a.label("b_ok4")

    a.addi(31, 0, 49)
    a.bltu(3, 1, "fail")   # 0xFFFFFFFB < 5 false
    a.bltu(1, 3, "b_ok5")  # 5 < 0xFFFFFFFB true
    a.jal(0, "fail")
    a.label("b_ok5")

    a.addi(31, 0, 50)
    a.bgeu(1, 3, "fail")   # 5 >= 0xFFFFFFFB false
    a.bgeu(3, 1, "b_ok6")  # 0xFFFFFFFB >= 5 true
    a.jal(0, "fail")
    a.label("b_ok6")

    # 7. JAL & JALR
    a.addi(31, 0, 51)
    jal_pc = a.pc()
    a.jal(13, "jal_tgt")
    a.jal(0, "fail")
    a.label("jal_tgt")
    check_reg(52, 13, jal_pc + 4)

    a.addi(31, 0, 53)
    a.auipc(14, 0)
    jalr_ret_pc = a.pc() + 12 # addi + jalr + fail_jump? Let's compute precisely
    a.addi(14, 14, 20)     # points to jalr_tgt (4*5 bytes after auipc)
    a.jalr(15, 14, 0)
    a.jal(0, "fail")       # skipped
    a.jal(0, "fail")       # skipped
    a.label("jalr_tgt")
    check_reg(54, 15, jalr_ret_pc - 4)

    # 8. Forwarding & double-hazard priority (MEM->EX overrides WB->EX)
    a.addi(20, 0, 1)
    a.addi(20, 20, 2)      # 3
    a.addi(20, 20, 4)      # 7
    a.add(5, 20, 20);      check_reg(55, 5, 14)

    # 9. Load-use stall immediately followed by arithmetic
    a.li(21, 42)
    a.sw(21, 10, 16)
    a.lw(22, 10, 16)
    a.addi(5, 22, 8);      check_reg(56, 5, 50)

    # 10. Simultaneous load-use stall + taken branch in MEM stage
    # When `beq` enters MEM (redirecting PC to "simult_ok"),
    # the `lw` in EX creates a load-use stall with `addi` in ID.
    # Buggy PC `.stall(stall)` drops the redirect and falls through to "fail"!
    a.addi(31, 0, 57)
    a.beq(1, 1, "simult_ok")  # EX -> MEM redirects PC
    a.lw(23, 10, 16)          # ID -> EX when beq is in MEM
    a.addi(24, 23, 1)         # IF -> ID: depends on x23 -> asserts stall!
    a.nop()
    a.label("fail_trampoline")
    a.jal(0, "fail")
    a.label("simult_ok")
    a.addi(25, 0, 99);     check_reg(58, 25, 99)

    # ALL PASSED -> write 1 to 0x0000_0FFC
    a.label("pass")
    a.lui(28, 0x1)
    a.addi(28, 28, -4)     # 0x0000_0FFC
    a.addi(27, 0, 1)
    a.sw(27, 28, 0)
    a.jal(0, "halt")

    # FAILURE -> write (test_id << 1) (>= 2) to 0x0000_0FFC
    a.label("fail")
    a.lui(28, 0x1)
    a.addi(28, 28, -4)     # 0x0000_0FFC
    a.slli(27, 31, 1)
    a.sw(27, 28, 0)
    a.label("halt")
    a.jal(0, "halt")

    return a.finalize()

if __name__ == "__main__":
    words = build()
    out_path = Path(__file__).resolve().parent.parent / "imem.mem"
    with out_path.open("w", encoding="ascii") as f:
        for w in words:
            f.write(f"{w:08x}\n")
    print(f"Generated {len(words)} instructions -> {out_path}")
