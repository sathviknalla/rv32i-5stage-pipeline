#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <vector>
#include "Vrv32i_axi_wrap.h"
#include "verilated.h"

static uint32_t rng_s = 0x1234567u;
static uint32_t xrand() {
    uint32_t x = rng_s;
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    return rng_s = x;
}

static void record_insn(uint32_t insn, uint64_t cov[37]) {
    uint32_t op = insn & 0x7F, f3 = (insn >> 12) & 7, f7 = (insn >> 25) & 0x7F;
    switch (op) {
        case 0x37: cov[0]++; break;
        case 0x17: cov[1]++; break;
        case 0x6F: cov[2]++; break;
        case 0x67: cov[3]++; break;
        case 0x63: if (f3 <= 1) cov[4+f3]++; else if (f3 >= 4) cov[6+(f3-4)]++; break;
        case 0x03: if (f3 <= 2) cov[10+f3]++; else if (f3 == 4 || f3 == 5) cov[13+(f3-4)]++; break;
        case 0x23: if (f3 <= 2) cov[15+f3]++; break;
        case 0x13:
            if (f3 == 0) cov[18]++; else if (f3 == 2) cov[19]++; else if (f3 == 3) cov[20]++;
            else if (f3 == 4) cov[21]++; else if (f3 == 6) cov[22]++; else if (f3 == 7) cov[23]++;
            else if (f3 == 1) cov[24]++; else if (f3 == 5 && !(f7 & 0x20)) cov[25]++;
            else if (f3 == 5 && (f7 & 0x20)) cov[26]++;
            break;
        case 0x33:
            if (f3 == 0 && !(f7 & 0x20)) cov[27]++; else if (f3 == 0 && (f7 & 0x20)) cov[28]++;
            else if (f3 == 1) cov[29]++; else if (f3 == 2) cov[30]++; else if (f3 == 3) cov[31]++;
            else if (f3 == 4) cov[32]++; else if (f3 == 5 && !(f7 & 0x20)) cov[33]++;
            else if (f3 == 5 && (f7 & 0x20)) cov[34]++; else if (f3 == 6) cov[35]++;
            else if (f3 == 7) cov[36]++;
            break;
        default: break;
    }
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 8) {
        fprintf(stderr, "Usage: %s <bin> <trace|-> <base_hex> <tohost_hex> <max_cyc> <max_delay> <seed> [cov_file]\n", argv[0]);
        return 2;
    }
    const char* bin_path   = argv[1];
    const char* trace_path = argv[2];
    uint32_t base_addr     = strtoul(argv[3], nullptr, 16);
    uint32_t tohost_addr   = strtoul(argv[4], nullptr, 16);
    uint64_t max_cycles    = strtoull(argv[5], nullptr, 10);
    uint32_t max_delay     = strtoul(argv[6], nullptr, 10);
    rng_s                  = strtoul(argv[7], nullptr, 10) | 1u;
    const char* cov_path   = (argc >= 9) ? argv[8] : nullptr;

    static uint8_t mem[0x400000];
    memset(mem, 0, sizeof(mem));
    std::ifstream f(bin_path, std::ios::binary);
    if (!f) return 2;
    std::vector<uint8_t> buf((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
    if (buf.size() > sizeof(mem)) buf.resize(sizeof(mem));
    memcpy(mem, buf.data(), buf.size());

    FILE* tf = nullptr;
    if (strcmp(trace_path, "-") != 0) { tf = fopen(trace_path, "w"); if (!tf) return 2; }

    Vrv32i_axi_wrap* top = new Vrv32i_axi_wrap;
    top->aclk = 0; top->aresetn = 0;
    top->im_arready = 0; top->im_rvalid = 0; top->im_rdata = 0x13; top->im_rresp = 0;
    top->dm_awready = 0; top->dm_wready = 0; top->dm_bvalid = 0; top->dm_bresp = 0;
    top->dm_arready = 0; top->dm_rvalid = 0; top->dm_rdata = 0; top->dm_rresp = 0;
    for (int i = 0; i < 4; i++) { top->aclk = 0; top->eval(); top->aclk = 1; top->eval(); }
    top->aresetn = 1;

    // AXI slave states
    bool im_r_pend = false; uint32_t im_r_addr = 0; int im_r_dly = 0;
    bool dm_r_pend = false; uint32_t dm_r_addr = 0; int dm_r_dly = 0;
    bool dm_aw_seen = false, dm_w_seen = false;
    uint32_t dm_aw_q = 0, dm_w_q = 0; uint8_t dm_ws_q = 0;
    bool dm_b_pend = false; int dm_b_dly = 0;

    // Protocol stability trackers
    bool p_imar = false, p_dmar = false, p_dmaw = false, p_dmw = false;
    uint32_t p_imar_a = 0, p_dmar_a = 0, p_dmaw_a = 0, p_dmw_d = 0; uint8_t p_dmw_s = 0;
    uint64_t proto_errs = 0;

    // Coverage bins
    uint64_t cov_insn[37] = {0}, cov_fwd_a[3] = {0}, cov_fwd_b[3] = {0};
    uint64_t cov_lu_stall = 0, cov_redir_wait = 0;
    uint64_t cov_br_t[6] = {0}, cov_br_nt[6] = {0};
    auto br_idx = [](uint32_t f3) -> int {
        if (f3 == 0) return 0; if (f3 == 1) return 1;
        if (f3 == 4) return 2; if (f3 == 5) return 3;
        if (f3 == 6) return 4; if (f3 == 7) return 5;
        return -1;
    };

    uint64_t cyc = 0, retired = 0;
    int status = 1;

    while (cyc < max_cycles) {
        top->aclk = 0; top->eval();
        // Drive independent random ready signals on all 5 channels
        top->im_arready = (!im_r_pend && (!max_delay || (xrand() % (max_delay + 1)) == 0));
        top->dm_arready = (!dm_r_pend && (!max_delay || (xrand() % (max_delay + 1)) == 0));
        top->dm_awready = (!dm_aw_seen && !dm_b_pend && (!max_delay || (xrand() % (max_delay + 1)) == 0));
        top->dm_wready  = (!dm_w_seen  && !dm_b_pend && (!max_delay || (xrand() % (max_delay + 1)) == 0));
        top->eval();

        // Check AXI4-Lite VALID/payload stability
        if (p_imar && (!top->im_arvalid || top->im_araddr != p_imar_a)) proto_errs++;
        if (p_dmar && (!top->dm_arvalid || top->dm_araddr != p_dmar_a)) proto_errs++;
        if (p_dmaw && (!top->dm_awvalid || top->dm_awaddr != p_dmaw_a)) proto_errs++;
        if (p_dmw  && (!top->dm_wvalid  || top->dm_wdata  != p_dmw_d || top->dm_wstrb != p_dmw_s)) proto_errs++;

        p_imar = top->im_arvalid && !top->im_arready; p_imar_a = top->im_araddr;
        p_dmar = top->dm_arvalid && !top->dm_arready; p_dmar_a = top->dm_araddr;
        p_dmaw = top->dm_awvalid && !top->dm_awready; p_dmaw_a = top->dm_awaddr;
        p_dmw  = top->dm_wvalid  && !top->dm_wready;  p_dmw_d  = top->dm_wdata; p_dmw_s = top->dm_wstrb;

        // Sample RTL coverage pre-posedge
        if (top->rv32i_axi_wrap__DOT__u_core__DOT__valid_ex && !top->rv32i_axi_wrap__DOT__u_core__DOT__pipe_stall) {
            uint32_t fa = top->rv32i_axi_wrap__DOT__u_core__DOT__forward_a;
            uint32_t fb = top->rv32i_axi_wrap__DOT__u_core__DOT__forward_b;
            if (fa <= 2) cov_fwd_a[fa]++;
            if (fb <= 2) cov_fwd_b[fb]++;
            if (top->rv32i_axi_wrap__DOT__u_core__DOT__Branch_ex) {
                int bi = br_idx(top->rv32i_axi_wrap__DOT__u_core__DOT__funct3_ex);
                if (bi >= 0) {
                    if (top->rv32i_axi_wrap__DOT__u_core__DOT__cond_ex) cov_br_t[bi]++;
                    else cov_br_nt[bi]++;
                }
            }
        }
        if (top->rv32i_axi_wrap__DOT__u_core__DOT__lu_stall && !top->rv32i_axi_wrap__DOT__u_core__DOT__pipe_stall) cov_lu_stall++;
        if (top->rv32i_axi_wrap__DOT__u_core__DOT__pipe_stall && top->rv32i_axi_wrap__DOT__u_core__DOT__pc_redirect) cov_redir_wait++;

        // Capture handshakes before posedge
        bool im_ar_hs = top->im_arvalid && top->im_arready; uint32_t im_ar_a = top->im_araddr;
        bool im_r_hs  = top->im_rvalid  && top->im_rready;
        bool dm_ar_hs = top->dm_arvalid && top->dm_arready; uint32_t dm_ar_a = top->dm_araddr;
        bool dm_r_hs  = top->dm_rvalid  && top->dm_rready;
        bool dm_aw_hs = top->dm_awvalid && top->dm_awready; uint32_t dm_aw_a = top->dm_awaddr;
        bool dm_w_hs  = top->dm_wvalid  && top->dm_wready;  uint32_t dm_w_d  = top->dm_wdata; uint8_t dm_w_s = top->dm_wstrb;
        bool dm_b_hs  = top->dm_bvalid  && top->dm_bready;

        bool cv = top->commit_valid;
        uint32_t cpc = top->commit_pc, cin = top->commit_instr;
        uint32_t crd = top->commit_rd, crdd = top->commit_rd_data;
        uint32_t cma = top->commit_mem_addr, cmwd = top->commit_mem_wdata;
        uint8_t cmwm = top->commit_mem_wmask;

        top->aclk = 1; top->eval();
        cyc++;

        // Update IMEM slave
        if (im_r_hs) { top->im_rvalid = 0; im_r_pend = false; }
        if (im_ar_hs) { im_r_pend = true; im_r_addr = im_ar_a; im_r_dly = max_delay ? (xrand() % (max_delay + 1)) : 0; }
        if (im_r_pend && !top->im_rvalid) {
            if (im_r_dly > 0) im_r_dly--;
            else {
                uint32_t off = im_r_addr - base_addr;
                uint32_t w = 0x13;
                if (im_r_addr >= base_addr && off + 4 <= sizeof(mem)) memcpy(&w, mem + off, 4);
                top->im_rdata = w; top->im_rresp = 0; top->im_rvalid = 1;
            }
        }

        // Update DMEM read slave
        if (dm_r_hs) { top->dm_rvalid = 0; dm_r_pend = false; }
        if (dm_ar_hs) { dm_r_pend = true; dm_r_addr = dm_ar_a; dm_r_dly = max_delay ? (xrand() % (max_delay + 1)) : 0; }
        if (dm_r_pend && !top->dm_rvalid) {
            if (dm_r_dly > 0) dm_r_dly--;
            else {
                uint32_t off = dm_r_addr - base_addr;
                uint32_t w = 0;
                if (dm_r_addr >= base_addr && off + 4 <= sizeof(mem)) memcpy(&w, mem + off, 4);
                top->dm_rdata = w; top->dm_rresp = 0; top->dm_rvalid = 1;
            }
        }

        // Update DMEM write slave (AW & W in either order)
        if (dm_b_hs) { top->dm_bvalid = 0; dm_b_pend = false; }
        if (dm_aw_hs) { dm_aw_seen = true; dm_aw_q = dm_aw_a; }
        if (dm_w_hs)  { dm_w_seen  = true; dm_w_q  = dm_w_d; dm_ws_q = dm_w_s; }
        if (dm_aw_seen && dm_w_seen && !dm_b_pend) {
            uint32_t off = dm_aw_q - base_addr;
            if (dm_aw_q >= base_addr && off + 4 <= sizeof(mem)) {
                for (int b = 0; b < 4; b++)
                    if ((dm_ws_q >> b) & 1) mem[off + b] = (dm_w_q >> (8 * b)) & 0xFF;
            }
            dm_aw_seen = false; dm_w_seen = false;
            dm_b_pend = true; dm_b_dly = max_delay ? (xrand() % (max_delay + 1)) : 0;
        }
        if (dm_b_pend && !top->dm_bvalid) {
            if (dm_b_dly > 0) dm_b_dly--;
            else { top->dm_bresp = 0; top->dm_bvalid = 1; }
        }

        if (cv) {
            retired++;
            record_insn(cin, cov_insn);
            if (tf) fprintf(tf, "%08x %08x %02u %08x %08x %08x %x\n", cpc, cin, crd, crdd, cma, cmwd, cmwm);
            if (cmwm != 0 && cma == tohost_addr) {
                printf("AXI_DONE %s cycles=%llu retired=%llu proto_errs=%llu im_err=%d dm_err=%d tohost=0x%08x\n",
                       (cmwd == 1 && proto_errs == 0 && !top->imem_bus_error && !top->dmem_bus_error) ? "PASS" : "FAIL",
                       (unsigned long long)cyc, (unsigned long long)retired, (unsigned long long)proto_errs,
                       (int)top->imem_bus_error, (int)top->dmem_bus_error, cmwd);
                status = (cmwd == 1 && proto_errs == 0 && !top->imem_bus_error && !top->dmem_bus_error) ? 0 : 1;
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
