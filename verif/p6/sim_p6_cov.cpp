#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <vector>
#include "Vrv32i_core_bus.h"
#include "verilated.h"

static uint32_t lfsr = 0xACE1u;
static uint32_t xrand() {
    uint32_t x = lfsr;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    return lfsr = x;
}

static void record_insn(uint32_t insn, uint64_t cov[37]) {
    uint32_t op = insn & 0x7F;
    uint32_t f3 = (insn >> 12) & 0x7;
    uint32_t f7 = (insn >> 25) & 0x7F;
    switch (op) {
        case 0x37: cov[0]++; break;  // LUI
        case 0x17: cov[1]++; break;  // AUIPC
        case 0x6F: cov[2]++; break;  // JAL
        case 0x67: cov[3]++; break;  // JALR
        case 0x63: if (f3 <= 1) cov[4+f3]++; else if (f3 >= 4) cov[6+(f3-4)]++; break; // BEQ,BNE,BLT,BGE,BLTU,BGEU (4..9)
        case 0x03: if (f3 <= 2) cov[10+f3]++; else if (f3 == 4 || f3 == 5) cov[13+(f3-4)]++; break; // LB,LH,LW,LBU,LHU (10..14)
        case 0x23: if (f3 <= 2) cov[15+f3]++; break; // SB,SH,SW (15..17)
        case 0x13: // OP-IMM (18..26)
            if (f3 == 0) cov[18]++; // ADDI
            else if (f3 == 2) cov[19]++; // SLTI
            else if (f3 == 3) cov[20]++; // SLTIU
            else if (f3 == 4) cov[21]++; // XORI
            else if (f3 == 6) cov[22]++; // ORI
            else if (f3 == 7) cov[23]++; // ANDI
            else if (f3 == 1) cov[24]++; // SLLI
            else if (f3 == 5 && (f7 & 0x20) == 0) cov[25]++; // SRLI
            else if (f3 == 5 && (f7 & 0x20) != 0) cov[26]++; // SRAI
            break;
        case 0x33: // OP (27..36)
            if (f3 == 0 && (f7 & 0x20) == 0) cov[27]++; // ADD
            else if (f3 == 0 && (f7 & 0x20) != 0) cov[28]++; // SUB
            else if (f3 == 1) cov[29]++; // SLL
            else if (f3 == 2) cov[30]++; // SLT
            else if (f3 == 3) cov[31]++; // SLTU
            else if (f3 == 4) cov[32]++; // XOR
            else if (f3 == 5 && (f7 & 0x20) == 0) cov[33]++; // SRL
            else if (f3 == 5 && (f7 & 0x20) != 0) cov[34]++; // SRA
            else if (f3 == 6) cov[35]++; // OR
            else if (f3 == 7) cov[36]++; // AND
            break;
        default: break;
    }
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 7) {
        fprintf(stderr, "Usage: %s <bin> <trace|-> <tohost_hex> <max_cyc> <max_delay> <seed> [cov_file]\n", argv[0]);
        return 2;
    }
    const char* bin_path   = argv[1];
    const char* trace_path = argv[2];
    uint32_t tohost_addr   = strtoul(argv[3], nullptr, 16);
    uint64_t max_cycles    = strtoull(argv[4], nullptr, 10);
    uint32_t max_delay     = strtoul(argv[5], nullptr, 10);
    lfsr                   = strtoul(argv[6], nullptr, 10) | 1u;
    const char* cov_path   = (argc >= 8) ? argv[7] : nullptr;

    static uint8_t mem[0x400000];
    memset(mem, 0, sizeof(mem));
    std::ifstream f(bin_path, std::ios::binary);
    if (!f) return 2;
    std::vector<uint8_t> buf((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
    if (buf.size() > sizeof(mem)) buf.resize(sizeof(mem));
    memcpy(mem, buf.data(), buf.size());

    FILE* tf = nullptr;
    if (strcmp(trace_path, "-") != 0) { tf = fopen(trace_path, "w"); if (!tf) return 2; }

    Vrv32i_core_bus* top = new Vrv32i_core_bus;
    top->clk = 0; top->rst = 1;
    top->imem_ready = 0; top->imem_rdata = 0x13;
    top->dmem_ready = 0; top->dmem_rdata = 0;
    for (int i = 0; i < 4; i++) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
    top->rst = 0;

    // Coverage bins
    uint64_t cov_insn[37] = {0};
    uint64_t cov_fwd_a[3] = {0}, cov_fwd_b[3] = {0}; // 0=none, 1=WB, 2=MEM
    uint64_t cov_lu_stall = 0, cov_redir_wait = 0;
    uint64_t cov_br_t[6] = {0}, cov_br_nt[6] = {0}; // BEQ,BNE,BLT,BGE,BLTU,BGEU

    auto br_idx = [](uint32_t f3) -> int {
        if (f3 == 0) return 0; if (f3 == 1) return 1;
        if (f3 == 4) return 2; if (f3 == 5) return 3;
        if (f3 == 6) return 4; if (f3 == 7) return 5;
        return -1;
    };

    uint32_t imem_dly = 0, dmem_dly = 0;
    uint32_t tohost_off = tohost_addr - 0x80000000u;
    uint64_t cyc = 0, retired = 0;
    int status = 1;

    while (cyc < max_cycles) {
        // Combinational ready decision before rising edge
        top->clk = 0; top->eval();
        if (top->imem_valid) {
            if (imem_dly == 0) {
                top->imem_ready = 1;
                uint32_t off = top->imem_addr - 0x80000000u;
                uint32_t w = 0x13;
                if (off + 4 <= sizeof(mem)) memcpy(&w, mem + off, 4);
                top->imem_rdata = w;
            } else { top->imem_ready = 0; imem_dly--; }
        } else { top->imem_ready = 0; }

        if (top->dmem_valid) {
            if (dmem_dly == 0) {
                top->dmem_ready = 1;
                uint32_t off = top->dmem_addr - 0x80000000u;
                if (!top->dmem_we && off + 4 <= sizeof(mem)) {
                    uint32_t w = 0; memcpy(&w, mem + off, 4);
                    top->dmem_rdata = w;
                }
            } else { top->dmem_ready = 0; dmem_dly--; }
        } else { top->dmem_ready = 0; }
        top->eval();

        // Sample coverage pre-posedge
        if (top->rv32i_core_bus__DOT__valid_ex && !top->rv32i_core_bus__DOT__pipe_stall) {
            uint32_t fa = top->rv32i_core_bus__DOT__forward_a;
            uint32_t fb = top->rv32i_core_bus__DOT__forward_b;
            if (fa <= 2) cov_fwd_a[fa]++;
            if (fb <= 2) cov_fwd_b[fb]++;
            if (top->rv32i_core_bus__DOT__Branch_ex) {
                int bi = br_idx(top->rv32i_core_bus__DOT__funct3_ex);
                if (bi >= 0) {
                    if (top->rv32i_core_bus__DOT__cond_ex) cov_br_t[bi]++;
                    else cov_br_nt[bi]++;
                }
            }
        }
        if (top->rv32i_core_bus__DOT__lu_stall && !top->rv32i_core_bus__DOT__pipe_stall) cov_lu_stall++;
        if (top->rv32i_core_bus__DOT__pipe_stall && top->rv32i_core_bus__DOT__pc_redirect) cov_redir_wait++;

        bool im_hs = top->imem_valid && top->imem_ready;
        bool dm_hs = top->dmem_valid && top->dmem_ready;
        bool dm_we = top->dmem_we;
        uint32_t dm_addr = top->dmem_addr, dm_wdata = top->dmem_wdata;
        uint8_t dm_strb = top->dmem_wstrb;

        bool cv = top->commit_valid;
        uint32_t cpc = top->commit_pc, cin = top->commit_instr;
        uint32_t crd = top->commit_rd, crdd = top->commit_rd_data;
        uint32_t cma = top->commit_mem_addr, cmwd = top->commit_mem_wdata;
        uint8_t cmwm = top->commit_mem_wmask;

        top->clk = 1; top->eval();
        cyc++;

        if (im_hs) imem_dly = max_delay ? (xrand() % (max_delay + 1)) : 0;
        if (dm_hs) {
            dmem_dly = max_delay ? (xrand() % (max_delay + 1)) : 0;
            if (dm_we) {
                uint32_t off = dm_addr - 0x80000000u;
                if (off + 4 <= sizeof(mem)) {
                    for (int b = 0; b < 4; b++)
                        if ((dm_strb >> b) & 1) mem[off + b] = (dm_wdata >> (8 * b)) & 0xFF;
                }
            }
        }
        if (cv) {
            retired++;
            record_insn(cin, cov_insn);
            if (tf) fprintf(tf, "%08x %08x %02u %08x %08x %08x %x\n", cpc, cin, crd, crdd, cma, cmwd, cmwm);
            if (cmwm != 0 && cma == tohost_addr) {
                printf("BUS_DONE %s cycles=%llu retired=%llu tohost=0x%08x\n",
                       (cmwd == 1) ? "PASS" : "FAIL", (unsigned long long)cyc, (unsigned long long)retired, cmwd);
                status = (cmwd == 1) ? 0 : 1;
                break;
            }
        }
    }
    if (tf) fclose(tf);
    if (cov_path) {
        FILE* cf = fopen(cov_path, "w");
        if (cf) {
            for (int i = 0; i < 37; i++) fprintf(cf, "insn[%d]=%llu\n", i, (unsigned long long)cov_insn[i]);
            for (int i = 0; i < 3; i++) fprintf(cf, "fwd_a[%d]=%llu\n", i, (unsigned long long)cov_fwd_a[i]);
            for (int i = 0; i < 3; i++) fprintf(cf, "fwd_b[%d]=%llu\n", i, (unsigned long long)cov_fwd_b[i]);
            fprintf(cf, "lu_stall=%llu\n", (unsigned long long)cov_lu_stall);
            fprintf(cf, "redir_wait=%llu\n", (unsigned long long)cov_redir_wait);
            for (int i = 0; i < 6; i++) fprintf(cf, "br_t[%d]=%llu\n", i, (unsigned long long)cov_br_t[i]);
            for (int i = 0; i < 6; i++) fprintf(cf, "br_nt[%d]=%llu\n", i, (unsigned long long)cov_br_nt[i]);
            fclose(cf);
        }
    }
    delete top;
    return status;
}
