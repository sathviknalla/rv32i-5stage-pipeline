#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include "Vaxi_lite_soc.h"
#include "verilated.h"

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) {
        std::fprintf(stderr, "Usage: %s <demo.bin> [max_cycles]\n", argv[0]);
        return 2;
    }
    const char* bin_path = argv[1];
    uint64_t max_cycles = (argc >= 3) ? std::strtoull(argv[2], nullptr, 10) : 20000000ULL;

    Vaxi_lite_soc dut;
    // Load binary directly into Verilator RAM array
    std::ifstream f(bin_path, std::ios::binary);
    if (!f) { std::perror("open bin"); return 2; }
    std::vector<uint8_t> buf((std::istreambuf_iterator<char>(f)), {});
    for (size_t i = 0; i + 4 <= buf.size() && (i / 4) < 16384; i += 4) {
        uint32_t w = 0;
        std::memcpy(&w, &buf[i], 4);
        dut.axi_lite_soc__DOT__ram[i / 4] = w;
    }

    dut.clk = 0;
    dut.aresetn = 0;
    for (int i = 0; i < 6; ++i) {
        dut.clk = 0; dut.eval();
        dut.clk = 1; dut.eval();
    }
    dut.aresetn = 1;

    uint64_t cycles = 0;
    while (cycles < max_cycles) {
        dut.clk = 0; dut.eval();
        dut.clk = 1; dut.eval();
        ++cycles;

        if (dut.uart_tx_valid) {
            std::putchar(static_cast<char>(dut.uart_tx_byte));
            std::fflush(stdout);
        }
        if (dut.halt_valid) {
            std::printf("SOC_HALT code=%u cycles=%llu retired=%llu axi_proto_errors=%u\n",
                dut.halt_code,
                static_cast<unsigned long long>(dut.perf_cycles),
                static_cast<unsigned long long>(dut.perf_retired),
                dut.axi_proto_errors);
            return (dut.halt_code == 1u && dut.axi_proto_errors == 0u) ? 0 : 1;
        }
    }
    std::printf("SOC_TIMEOUT cycles=%llu axi_proto_errors=%u\n",
        static_cast<unsigned long long>(cycles), dut.axi_proto_errors);
    return 1;
}
