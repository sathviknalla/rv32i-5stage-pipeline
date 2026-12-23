#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>
#include "Vrv32i_core.h"
#include "verilated.h"

static constexpr uint32_t BASE_ADDR = 0x80000000u;
static constexpr uint32_t MEM_BYTES = 4u * 1024u * 1024u; // 4 MB unified memory

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 5) {
        std::fprintf(stderr, "Usage: %s <prog.bin> <rtl_commit.log> <tohost_hex> <max_cycles>\n", argv[0]);
        return 2;
    }
    const char* bin_path = argv[1];
    const char* log_path = argv[2];
    uint32_t tohost_addr = static_cast<uint32_t>(std::strtoul(argv[3], nullptr, 16));
    uint64_t max_cycles  = std::strtoull(argv[4], nullptr, 10);

    std::vector<uint8_t> mem(MEM_BYTES, 0);
    {
        std::ifstream f(bin_path, std::ios::binary);
        if (!f) { std::perror("open bin"); return 2; }
        f.read(reinterpret_cast<char*>(mem.data()), MEM_BYTES);
    }

    std::FILE* log_fp = std::fopen(log_path, "w");
    if (!log_fp) { std::perror("open log"); return 2; }

    Vrv32i_core dut;
    dut.clk = 0;
    dut.rst = 1;
    dut.instr_if = 0x00000013u;
    dut.mem_read_data_mem = 0;

    auto read_mem = [&](uint32_t addr, uint8_t funct3) -> uint32_t {
        if (addr < BASE_ADDR || (addr - BASE_ADDR) >= MEM_BYTES) return 0;
        uint32_t off = addr - BASE_ADDR;
        uint32_t w = 0;
        uint32_t aligned = off & ~3u;
        if (aligned + 4 <= MEM_BYTES) std::memcpy(&w, &mem[aligned], 4);
        switch (funct3) {
            case 0: return static_cast<uint32_t>(static_cast<int32_t>(static_cast<int8_t>((w >> ((off & 3) * 8)) & 0xFF)));
            case 1: return static_cast<uint32_t>(static_cast<int32_t>(static_cast<int16_t>((w >> ((off & 2) * 8)) & 0xFFFF)));
            case 2: return w;
            case 4: return (w >> ((off & 3) * 8)) & 0xFFu;
            case 5: return (w >> ((off & 2) * 8)) & 0xFFFFu;
            default: return 0;
        }
    };

    auto write_mem = [&](uint32_t addr, uint32_t data, uint8_t funct3) {
        if (addr < BASE_ADDR || (addr - BASE_ADDR) >= MEM_BYTES) return;
        uint32_t off = addr - BASE_ADDR;
        switch (funct3 & 3) {
            case 0: mem[off] = static_cast<uint8_t>(data & 0xFFu); break;
            case 1: if (off + 2 <= MEM_BYTES) { mem[off] = data & 0xFFu; mem[off + 1] = (data >> 8) & 0xFFu; } break;
            case 2: if (off + 4 <= MEM_BYTES) { std::memcpy(&mem[off], &data, 4); } break;
            default: break;
        }
    };

    auto drive_combinational = [&]() {
        uint32_t pc = dut.pc_if;
        if (pc >= BASE_ADDR && (pc - BASE_ADDR) + 4 <= MEM_BYTES) {
            uint32_t ins = 0;
            std::memcpy(&ins, &mem[pc - BASE_ADDR], 4);
            dut.instr_if = ins;
        } else {
            dut.instr_if = 0x00000013u;
        }
        dut.mem_read_data_mem = dut.MemRead_mem ? read_mem(dut.alu_result_mem, dut.funct3_mem) : 0u;
    };

    // Reset 4 cycles
    for (int i = 0; i < 4; ++i) {
        dut.clk = 0; drive_combinational(); dut.eval();
        dut.clk = 1; dut.eval();
    }
    dut.rst = 0;

    uint64_t cycles = 0;
    uint64_t retired = 0;
    while (cycles < max_cycles) {
        dut.clk = 0;
        drive_combinational();
        dut.eval();

        // Capture store occurring on upcoming posedge
        bool do_write = (dut.MemWrite_mem != 0);
        uint32_t wr_addr = dut.alu_result_mem;
        uint32_t wr_data = dut.write_data_mem;
        uint8_t  wr_f3   = dut.funct3_mem;

        dut.clk = 1;
        dut.eval();
        if (do_write) write_mem(wr_addr, wr_data, wr_f3);

        // Re-evaluate combinational reads after posedge state update (so MEM stage sees updated mem)
        drive_combinational();
        dut.eval();

        ++cycles;
        if (dut.commit_valid) {
            ++retired;
            std::fprintf(log_fp, "%08x %08x %02u %08x %08x %08x %01x\n",
                dut.commit_pc, dut.commit_instr, static_cast<unsigned>(dut.commit_rd),
                dut.commit_rd_data, dut.commit_mem_addr, dut.commit_mem_wdata,
                static_cast<unsigned>(dut.commit_mem_wmask));
            if (dut.commit_mem_wmask != 0 && dut.commit_mem_addr == tohost_addr) {
                std::fclose(log_fp);
                if (dut.commit_mem_wdata == 1u) {
                    std::printf("RTL_DONE PASS cycles=%llu retired=%llu tohost=0x%08x\n",
                        static_cast<unsigned long long>(cycles),
                        static_cast<unsigned long long>(retired),
                        dut.commit_mem_wdata);
                    return 0;
                } else {
                    std::printf("RTL_DONE FAIL cycles=%llu retired=%llu tohost=0x%08x\n",
                        static_cast<unsigned long long>(cycles),
                        static_cast<unsigned long long>(retired),
                        dut.commit_mem_wdata);
                    return 1;
                }
            }
        }
    }
    std::fclose(log_fp);
    std::printf("RTL_DONE TIMEOUT cycles=%llu retired=%llu pc=0x%08x\n",
        static_cast<unsigned long long>(cycles),
        static_cast<unsigned long long>(retired),
        dut.pc_if);
    return 1;
}
