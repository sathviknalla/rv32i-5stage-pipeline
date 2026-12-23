#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <fstream>
#include <vector>
#include "Vrv32i_soc.h"
#ifdef VERILATOR_V5
#include "Vrv32i_soc___024root.h"
#define ROOT(t) ((t)->rootp)
#else
#define ROOT(t) (t)
#endif
#include "verilated.h"

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 4) {
        fprintf(stderr, "Usage: %s <bin_file> <tohost_hex> <max_cycles>\n", argv[0]);
        return 2;
    }
    const char* bin_path = argv[1];
    uint32_t tohost_addr = strtoul(argv[2], nullptr, 16);
    uint64_t max_cycles  = strtoull(argv[3], nullptr, 10);
    uint32_t tohost_word = (tohost_addr - 0x80000000u) >> 2;

    Vrv32i_soc* top = new Vrv32i_soc;
    for (int i = 0; i < 16384; i++) ROOT(top)->rv32i_soc__DOT__u_ram__DOT__mem[i] = 0;

    std::ifstream f(bin_path, std::ios::binary);
    if (!f) { fprintf(stderr, "Cannot open %s\n", bin_path); return 2; }
    std::vector<uint8_t> buf((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
    for (size_t i = 0; i < buf.size() && i < 65536; i += 4) {
        uint32_t w = 0;
        for (int b = 0; b < 4 && (i + b) < buf.size(); b++) w |= ((uint32_t)buf[i + b]) << (8 * b);
        ROOT(top)->rv32i_soc__DOT__u_ram__DOT__mem[i >> 2] = w;
    }

    top->clk = 0;
    top->aresetn = 0;
    for (int c = 0; c < 6; c++) {
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
    }
    top->aresetn = 1;

    uint64_t cyc = 0;
    while (cyc < max_cycles) {
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
        cyc++;

        if (top->console_valid) {
            putchar((char)top->console_data);
            fflush(stdout);
        }

        uint32_t th = ROOT(top)->rv32i_soc__DOT__u_ram__DOT__mem[tohost_word];
        if (th != 0) {
            uint64_t ret = ROOT(top)->rv32i_soc__DOT__u_core__DOT__perf_retired;
            uint64_t lu  = ROOT(top)->rv32i_soc__DOT__u_core__DOT__perf_lu_stalls;
            uint64_t br  = ROOT(top)->rv32i_soc__DOT__u_core__DOT__perf_br_flushes;
            uint64_t iw  = ROOT(top)->rv32i_soc__DOT__u_core__DOT__perf_imem_waits;
            uint64_t dw  = ROOT(top)->rv32i_soc__DOT__u_core__DOT__perf_dmem_waits;
            printf("SOC_DONE %s cycles=%llu retired=%llu cpi=%.4f lu=%llu br=%llu iw=%llu dw=%llu tohost=0x%08x imem_err=%d dmem_err=%d\n",
                   (th == 1) ? "PASS" : "FAIL",
                   (unsigned long long)cyc,
                   (unsigned long long)ret,
                   ret ? ((double)cyc / (double)ret) : 0.0,
                   (unsigned long long)lu,
                   (unsigned long long)br,
                   (unsigned long long)iw,
                   (unsigned long long)dw,
                   th,
                   (int)top->imem_bus_error, (int)top->dmem_bus_error);
            int ok = (th == 1 && !top->imem_bus_error && !top->dmem_bus_error) ? 0 : 1;
            delete top;
            return ok;
        }
    }
    fprintf(stderr, "SOC_TIMEOUT after %llu cycles pc=0x%08x im_st=%d dm_st=%d im_err=%d dmem_err=%d dmem_addr=0x%08x dmem_valid=%d dmem_we=%d\n",
            (unsigned long long)max_cycles,
            ROOT(top)->rv32i_soc__DOT__u_core__DOT__pc_if,
            (int)ROOT(top)->rv32i_soc__DOT__im_st,
            (int)ROOT(top)->rv32i_soc__DOT__dm_st,
            (int)top->imem_bus_error,
            (int)top->dmem_bus_error,
            ROOT(top)->rv32i_soc__DOT__u_core__DOT__alu_result_mem,
            (int)ROOT(top)->rv32i_soc__DOT__dmem_valid,
            (int)ROOT(top)->rv32i_soc__DOT__u_core__DOT__MemWrite_mem);
    delete top;
    return 1;
}
