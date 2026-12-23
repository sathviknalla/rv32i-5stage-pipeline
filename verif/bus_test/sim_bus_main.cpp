#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <random>
#include <vector>
#include "Vrv32i_core_bus.h"
#include "verilated.h"

static constexpr uint32_t BASE_ADDR = 0x80000000u;
static constexpr uint32_t MEM_BYTES = 4u * 1024u * 1024u; // 4 MB unified memory
static constexpr uint32_t MMIO_CONSOLE = 0x10000000u;
static constexpr uint32_t MMIO_TIMER   = 0x10001000u;

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 7) {
        std::fprintf(stderr,
            "Usage: %s <prog.bin> <rtl_commit.log> <tohost_hex> <max_cycles> <max_stall> <seed>\n",
            argv[0]);
        return 2;
    }
    const char* bin_path = argv[1];
    const char* log_path = argv[2];
    uint32_t tohost_addr = static_cast<uint32_t>(std::strtoul(argv[3], nullptr, 16));
    uint64_t max_cycles  = std::strtoull(argv[4], nullptr, 10);
    int max_stall        = std::atoi(argv[5]);
    uint32_t rng_seed    = static_cast<uint32_t>(std::strtoul(argv[6], nullptr, 10));

    std::mt19937 rng(rng_seed);
    std::uniform_int_distribution<int> stall_dist(0, max_stall > 0 ? max_stall : 0);

    std::vector<uint8_t> mem(MEM_BYTES, 0);
    {
        std::ifstream f(bin_path, std::ios::binary);
        if (!f) { std::perror("open bin"); return 2; }
        f.read(reinterpret_cast<char*>(mem.data()), MEM_BYTES);
    }

    std::FILE* log_fp = (std::strcmp(log_path, "-") == 0) ? nullptr : std::fopen(log_path, "w");

    Vrv32i_core_bus dut;
    dut.clk = 0;
    dut.rst = 1;
    dut.imem_ready = 1;
    dut.imem_rdata = 0x00000013u;
    dut.dmem_ready = 1;
    dut.dmem_rdata = 0;

    auto read_word = [&](uint32_t addr) -> uint32_t {
        if (addr == MMIO_TIMER)     return static_cast<uint32_t>(dut.perf_cycles & 0xFFFFFFFFu);
        if (addr == MMIO_TIMER + 4) return static_cast<uint32_t>((dut.perf_cycles >> 32) & 0xFFFFFFFFu);
        if (addr < BASE_ADDR || (addr - BASE_ADDR) + 4 > MEM_BYTES) return 0;
        uint32_t w = 0;
        std::memcpy(&w, &mem[addr - BASE_ADDR], 4);
        return w;
    };

    auto write_word = [&](uint32_t addr, uint32_t data, uint8_t wstrb) {
        if (addr == MMIO_CONSOLE) {
            if (wstrb & 1) std::putchar(static_cast<char>(data & 0xFF));
            return;
        }
        if (addr < BASE_ADDR || (addr - BASE_ADDR) + 4 > MEM_BYTES) return;
        uint32_t off = addr - BASE_ADDR;
        for (int b = 0; b < 4; ++b) {
            if (wstrb & (1 << b)) mem[off + b] = static_cast<uint8_t>((data >> (8 * b)) & 0xFF);
        }
    };

    for (int i = 0; i < 4; ++i) {
        dut.clk = 0; dut.eval();
        dut.clk = 1; dut.eval();
    }
    dut.rst = 0;

    int imem_cd = 0;
    int dmem_cd = 0;
    uint32_t prev_imem_addr = 0xFFFFFFFFu;
    uint32_t prev_dmem_addr = 0xFFFFFFFFu;
    bool imem_active = false;
    bool dmem_active = false;
    uint64_t cycles = 0;
    uint64_t retired = 0;

    while (cycles < max_cycles) {
        dut.clk = 0;
        dut.eval();

        // Random independent ready delays per request
        if (dut.imem_valid) {
            if (!imem_active || dut.imem_addr != prev_imem_addr) {
                imem_cd = (max_stall > 0) ? stall_dist(rng) : 0;
                imem_active = true;
                prev_imem_addr = dut.imem_addr;
            }
            dut.imem_ready = (imem_cd == 0) ? 1 : 0;
            dut.imem_rdata = read_word(dut.imem_addr);
        } else {
            dut.imem_ready = 0;
            imem_active = false;
        }

        if (dut.dmem_valid) {
            if (!dmem_active || dut.dmem_addr != prev_dmem_addr) {
                dmem_cd = (max_stall > 0) ? stall_dist(rng) : 0;
                dmem_active = true;
                prev_dmem_addr = dut.dmem_addr;
            }
            dut.dmem_ready = (dmem_cd == 0) ? 1 : 0;
            dut.dmem_rdata = read_word(dut.dmem_addr);
        } else {
            dut.dmem_ready = 0;
            dmem_active = false;
        }

        dut.eval();

        // Commit trace (sampled BEFORE posedge when commit_valid == 1!)
        bool do_commit = (dut.commit_valid != 0);
        uint32_t c_pc    = dut.commit_pc;
        uint32_t c_instr = dut.commit_instr;
        uint8_t  c_rd    = dut.commit_rd;
        uint32_t c_rdd   = dut.commit_rd_data;
        uint32_t c_ma    = dut.commit_mem_addr;
        uint32_t c_mw    = dut.commit_mem_wdata;
        uint8_t  c_mm    = dut.commit_mem_wmask;

        bool do_dmem_wr  = (dut.dmem_valid && dut.dmem_ready && dut.dmem_we);
        uint32_t wr_addr = dut.dmem_addr;
        uint32_t wr_data = dut.dmem_wdata;
        uint8_t  wr_strb = dut.dmem_wstrb;

        bool imem_hs = (dut.imem_valid && dut.imem_ready);
        bool dmem_hs = (dut.dmem_valid && dut.dmem_ready);

        dut.clk = 1;
        dut.eval();

        if (do_dmem_wr) write_word(wr_addr, wr_data, wr_strb);
        if (imem_hs) imem_active = false;
        else if (imem_cd > 0) --imem_cd;
        if (dmem_hs) dmem_active = false;
        else if (dmem_cd > 0) --dmem_cd;

        ++cycles;
        if (do_commit) {
            ++retired;
            if (log_fp) {
                std::fprintf(log_fp, "%08x %08x %02u %08x %08x %08x %01x\n",
                    c_pc, c_instr, static_cast<unsigned>(c_rd), c_rdd, c_ma, c_mw,
                    static_cast<unsigned>(c_mm));
            }
            if (c_mm != 0 && c_ma == tohost_addr) {
                if (log_fp) std::fclose(log_fp);
                std::printf(
                    "BUS_DONE %s cycles=%llu retired=%llu lu_stalls=%llu br_flushes=%llu imem_waits=%llu dmem_waits=%llu tohost=0x%08x\n",
                    (c_mw == 1u) ? "PASS" : "FAIL",
                    static_cast<unsigned long long>(dut.perf_cycles),
                    static_cast<unsigned long long>(dut.perf_retired),
                    static_cast<unsigned long long>(dut.perf_lu_stalls),
                    static_cast<unsigned long long>(dut.perf_br_flushes),
                    static_cast<unsigned long long>(dut.perf_imem_waits),
                    static_cast<unsigned long long>(dut.perf_dmem_waits),
                    c_mw);
                return (c_mw == 1u) ? 0 : 1;
            }
        }
    }
    if (log_fp) std::fclose(log_fp);
    std::printf("BUS_DONE TIMEOUT cycles=%llu retired=%llu pc=0x%08x\n",
        static_cast<unsigned long long>(cycles), static_cast<unsigned long long>(retired), dut.imem_addr);
    return 1;
}
