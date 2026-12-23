`timescale 1ns/1ps

// Wrapper exposing AXI4-Lite IMEM + DMEM master ports of rv32i_core_bus
// for full end-to-end verification (directed, ACT4, 500-seed Spike lockstep).
module rv32i_axi_wrap #(
    parameter [31:0] RESET_PC     = 32'h8000_0000,
    parameter        FIX_LOAD_USE = 1,
    parameter        BRANCH_IN_EX = 0
)(
    input  wire        aclk,
    input  wire        aresetn,

    // Sticky AXI error flags
    output wire        imem_bus_error,
    output wire        dmem_bus_error,

    // AXI4-Lite IMEM Master (Read-only)
    output wire [31:0] im_araddr,
    output wire [2:0]  im_arprot,
    output wire        im_arvalid,
    input  wire        im_arready,
    input  wire [31:0] im_rdata,
    input  wire [1:0]  im_rresp,
    input  wire        im_rvalid,
    output wire        im_rready,

    // AXI4-Lite DMEM Master (Read/Write)
    output wire [31:0] dm_awaddr,
    output wire [2:0]  dm_awprot,
    output wire        dm_awvalid,
    input  wire        dm_awready,
    output wire [31:0] dm_wdata,
    output wire [3:0]  dm_wstrb,
    output wire        dm_wvalid,
    input  wire        dm_wready,
    input  wire [1:0]  dm_bresp,
    input  wire        dm_bvalid,
    output wire        dm_bready,
    output wire [31:0] dm_araddr,
    output wire [2:0]  dm_arprot,
    output wire        dm_arvalid,
    input  wire        dm_arready,
    input  wire [31:0] dm_rdata,
    input  wire [1:0]  dm_rresp,
    input  wire        dm_rvalid,
    output wire        dm_rready,

    // Commit trace interface
    output wire        commit_valid,
    output wire [31:0] commit_pc,
    output wire [31:0] commit_instr,
    output wire [4:0]  commit_rd,
    output wire [31:0] commit_rd_data,
    output wire [31:0] commit_mem_addr,
    output wire [31:0] commit_mem_wdata,
    output wire [3:0]  commit_mem_wmask,

    // Performance counters
    output wire [63:0] perf_cycles,
    output wire [63:0] perf_retired,
    output wire [63:0] perf_lu_stalls,
    output wire [63:0] perf_br_flushes,
    output wire [63:0] perf_imem_waits,
    output wire [63:0] perf_dmem_waits
);
    wire rst = ~aresetn;

    wire        imem_valid, imem_ready;
    wire [31:0] imem_addr, imem_rdata;
    wire        dmem_valid, dmem_ready, dmem_we;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire [3:0]  dmem_wstrb;

    rv32i_core_bus #(
        .RESET_PC(RESET_PC),
        .FIX_LOAD_USE(FIX_LOAD_USE),
        .BRANCH_IN_EX(BRANCH_IN_EX)
    ) u_core (
        .clk(aclk), .rst(rst),
        .imem_valid(imem_valid), .imem_ready(imem_ready),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .dmem_valid(dmem_valid), .dmem_ready(dmem_ready),
        .dmem_addr(dmem_addr), .dmem_we(dmem_we),
        .dmem_wstrb(dmem_wstrb), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .commit_valid(commit_valid), .commit_pc(commit_pc), .commit_instr(commit_instr),
        .commit_rd(commit_rd), .commit_rd_data(commit_rd_data),
        .commit_mem_addr(commit_mem_addr), .commit_mem_wdata(commit_mem_wdata),
        .commit_mem_wmask(commit_mem_wmask),
        .perf_cycles(perf_cycles), .perf_retired(perf_retired),
        .perf_lu_stalls(perf_lu_stalls), .perf_br_flushes(perf_br_flushes),
        .perf_imem_waits(perf_imem_waits), .perf_dmem_waits(perf_dmem_waits)
    );

    axi_lite_imem_master u_imem_axi (
        .aclk(aclk), .aresetn(aresetn),
        .imem_valid(imem_valid), .imem_ready(imem_ready),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .bus_error(imem_bus_error),
        .m_axi_araddr(im_araddr), .m_axi_arprot(im_arprot),
        .m_axi_arvalid(im_arvalid), .m_axi_arready(im_arready),
        .m_axi_rdata(im_rdata), .m_axi_rresp(im_rresp),
        .m_axi_rvalid(im_rvalid), .m_axi_rready(im_rready)
    );

    axi_lite_dmem_master u_dmem_axi (
        .aclk(aclk), .aresetn(aresetn),
        .dmem_valid(dmem_valid), .dmem_ready(dmem_ready),
        .dmem_addr(dmem_addr), .dmem_we(dmem_we),
        .dmem_wstrb(dmem_wstrb), .dmem_wdata(dmem_wdata), .dmem_rdata(dmem_rdata),
        .bus_error(dmem_bus_error),
        .m_axi_awaddr(dm_awaddr), .m_axi_awprot(dm_awprot),
        .m_axi_awvalid(dm_awvalid), .m_axi_awready(dm_awready),
        .m_axi_wdata(dm_wdata), .m_axi_wstrb(dm_wstrb),
        .m_axi_wvalid(dm_wvalid), .m_axi_wready(dm_wready),
        .m_axi_bresp(dm_bresp), .m_axi_bvalid(dm_bvalid), .m_axi_bready(dm_bready),
        .m_axi_araddr(dm_araddr), .m_axi_arprot(dm_arprot),
        .m_axi_arvalid(dm_arvalid), .m_axi_arready(dm_arready),
        .m_axi_rdata(dm_rdata), .m_axi_rresp(dm_rresp),
        .m_axi_rvalid(dm_rvalid), .m_axi_rready(dm_rready)
    );
endmodule
