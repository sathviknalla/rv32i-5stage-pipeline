`timescale 1ns/1ps

// P5 RV32I + Systolic Accelerator AXI4-Lite SoC Top
// Memory map:
//   0x8000_0000 - 0x8000_FFFF : 64 KB dual-port byte-enable BRAM-inferable RAM
//   0x1000_0000               : Write-only console register (top-level ports)
//   0x1000_1000 / 0x1000_1004 : Read-only 64-bit cycle counter (low / high)
//   0x2000_0000 - 0x2000_0FFF : 4x4 INT8 sparse systolic accelerator (AXI4-Lite)
//   All other addresses       : SLVERR (2'b10)
module rv32i_soc #(
    parameter        BRANCH_IN_EX = 1,
    parameter        FIX_LOAD_USE = 1,
    parameter        INIT_FILE    = ""
)(
    input  wire       clk,
    input  wire       aresetn,

    // Write-only console register @ 0x1000_0000
    output reg        console_valid,
    output reg  [7:0] console_data,

    // Sticky AXI4-Lite error flags
    output wire       imem_bus_error,
    output wire       dmem_bus_error
);
    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;

    wire rst = ~aresetn;

    // ------------------------------------------------------------------
    // RV32I Core (valid/ready handshake)
    // ------------------------------------------------------------------
    wire        imem_valid, imem_ready;
    wire [31:0] imem_addr, imem_rdata;
    wire        dmem_valid, dmem_ready, dmem_we;
    wire [31:0] dmem_addr, dmem_wdata, dmem_rdata;
    wire [3:0]  dmem_wstrb;

    wire        commit_valid;
    wire [31:0] commit_pc, commit_instr, commit_rd_data, commit_mem_addr, commit_mem_wdata;
    wire [4:0]  commit_rd;
    wire [3:0]  commit_mem_wmask;
    wire [63:0] perf_cycles, perf_retired, perf_lu_stalls, perf_br_flushes, perf_imem_waits, perf_dmem_waits;

    rv32i_core_bus #(
        .RESET_PC(32'h8000_0000),
        .FIX_LOAD_USE(FIX_LOAD_USE),
        .BRANCH_IN_EX(BRANCH_IN_EX)
    ) u_core (
        .clk(clk), .rst(rst),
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

    // ------------------------------------------------------------------
    // AXI4-Lite Master Adapters (imem + dmem)
    // ------------------------------------------------------------------
    wire [31:0] im_araddr;
    wire [2:0]  im_arprot;
    wire        im_arvalid;
    reg         im_arready;
    reg  [31:0] im_rdata;
    reg  [1:0]  im_rresp;
    reg         im_rvalid;
    wire        im_rready;

    axi_lite_imem_master u_imem_axi (
        .aclk(clk), .aresetn(aresetn),
        .imem_valid(imem_valid), .imem_ready(imem_ready),
        .imem_addr(imem_addr), .imem_rdata(imem_rdata),
        .bus_error(imem_bus_error),
        .m_axi_araddr(im_araddr), .m_axi_arprot(im_arprot),
        .m_axi_arvalid(im_arvalid), .m_axi_arready(im_arready),
        .m_axi_rdata(im_rdata), .m_axi_rresp(im_rresp),
        .m_axi_rvalid(im_rvalid), .m_axi_rready(im_rready)
    );

    wire [31:0] dm_awaddr, dm_wdata, dm_araddr;
    wire [2:0]  dm_awprot, dm_arprot;
    wire [3:0]  dm_wstrb;
    wire        dm_awvalid, dm_wvalid, dm_bready, dm_arvalid, dm_rready;
    reg         dm_awready, dm_wready, dm_bvalid, dm_arready, dm_rvalid;
    reg  [1:0]  dm_bresp, dm_rresp;
    reg  [31:0] dm_rdata;

    axi_lite_dmem_master u_dmem_axi (
        .aclk(clk), .aresetn(aresetn),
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

    // ------------------------------------------------------------------
    // 64 KB True Dual-Port Synchronous Byte-Enable RAM
    // ------------------------------------------------------------------
    wire        ram_a_en   = (im_st == IM_IDLE) && im_arvalid && (im_araddr[31:16] == 16'h8000);
    wire [13:0] ram_a_addr = im_araddr[15:2];
    wire [31:0] ram_a_rdata;

    wire        dm_rd_ram_go = (dm_st == DM_IDLE) && !aw_seen && !w_seen && !dm_awvalid && !dm_wvalid && dm_arvalid && (dm_araddr[31:16] == 16'h8000);
    wire        dm_wr_ram_go = (dm_st == DM_WR_DEC) && dm_wr_ram;
    wire        ram_b_en     = dm_rd_ram_go || dm_wr_ram_go;
    wire [3:0]  ram_b_we     = dm_wr_ram_go ? ws_q : 4'd0;
    wire [13:0] ram_b_addr   = dm_wr_ram_go ? aw_q[15:2] : dm_araddr[15:2];
    wire [31:0] ram_b_wdata  = w_q;
    wire [31:0] ram_b_rdata;

    bram_64k #(.WORDS(16384), .INIT_FILE(INIT_FILE)) u_ram (
        .clk(clk),
        .a_en(ram_a_en), .a_addr(ram_a_addr), .a_rdata(ram_a_rdata),
        .b_en(ram_b_en), .b_we(ram_b_we), .b_addr(ram_b_addr),
        .b_wdata(ram_b_wdata), .b_rdata(ram_b_rdata)
    );

    // ------------------------------------------------------------------
    // AXI4-Lite Systolic Accelerator Slave @ 0x2000_0000
    // ------------------------------------------------------------------
    reg  [11:0] sa_awaddr, sa_araddr;
    reg         sa_awvalid, sa_wvalid, sa_bready, sa_arvalid, sa_rready;
    reg  [31:0] sa_wdata;
    reg  [3:0]  sa_wstrb;
    wire        sa_awready, sa_wready, sa_bvalid, sa_arready, sa_rvalid;
    wire [1:0]  sa_bresp, sa_rresp;
    wire [31:0] sa_rdata;

    axi_systolic_wrapper #(.N(4), .K(4), .GATE(1)) u_sa (
        .aclk(clk), .aresetn(aresetn),
        .s_axi_awaddr(sa_awaddr), .s_axi_awvalid(sa_awvalid), .s_axi_awready(sa_awready),
        .s_axi_wdata(sa_wdata), .s_axi_wstrb(sa_wstrb), .s_axi_wvalid(sa_wvalid), .s_axi_wready(sa_wready),
        .s_axi_bresp(sa_bresp), .s_axi_bvalid(sa_bvalid), .s_axi_bready(sa_bready),
        .s_axi_araddr(sa_araddr), .s_axi_arvalid(sa_arvalid), .s_axi_arready(sa_arready),
        .s_axi_rdata(sa_rdata), .s_axi_rresp(sa_rresp), .s_axi_rvalid(sa_rvalid), .s_axi_rready(sa_rready)
    );

    // ------------------------------------------------------------------
    // IMEM AXI4-Lite Slave -> RAM Port A (1-cycle synchronous BRAM read)
    // ------------------------------------------------------------------
    reg [1:0] im_st;
    localparam [1:0] IM_IDLE = 2'd0, IM_WAIT = 2'd1, IM_RESP = 2'd2;
    reg im_hit_ram;

    always @(posedge clk) begin
        if (!aresetn) begin
            im_st      <= IM_IDLE;
            im_arready <= 1'b0;
            im_rvalid  <= 1'b0;
            im_rresp   <= RESP_OKAY;
            im_rdata   <= 32'h0000_0013;
            im_hit_ram <= 1'b0;
        end else begin
            im_arready <= 1'b0;

            case (im_st)
                IM_IDLE: begin
                    if (im_arvalid) begin
                        im_arready <= 1'b1;
                        im_hit_ram <= (im_araddr[31:16] == 16'h8000);
                        im_st <= IM_WAIT;
                    end
                end
                IM_WAIT: begin
                    im_rvalid <= 1'b1;
                    if (im_hit_ram) begin
                        im_rdata <= ram_a_rdata;
                        im_rresp <= RESP_OKAY;
                    end else begin
                        im_rdata <= 32'h0000_0013;
                        im_rresp <= RESP_SLVERR;
                    end
                    im_st <= IM_RESP;
                end
                IM_RESP: begin
                    if (im_rvalid && im_rready) begin
                        im_rvalid <= 1'b0;
                        im_st     <= IM_IDLE;
                    end
                end
                default: im_st <= IM_IDLE;
            endcase
        end
    end

    // ------------------------------------------------------------------
    // DMEM AXI4-Lite Interconnect -> RAM Port B / Console / Cycles / SA
    // ------------------------------------------------------------------
    wire dm_wr_ram     = (aw_q[31:16] == 16'h8000);
    wire dm_wr_console = (aw_q == 32'h1000_0000);
    wire dm_wr_sa      = (aw_q[31:12] == 20'h20000);

    reg        aw_seen, w_seen;
    reg [31:0] aw_q, w_q;
    reg [3:0]  ws_q;

    reg [2:0] dm_st;
    localparam [2:0] DM_IDLE    = 3'd0,
                     DM_WR_DEC  = 3'd1,
                     DM_WR_SA   = 3'd2,
                     DM_WR_SA_B = 3'd3,
                     DM_B_RESP  = 3'd4,
                     DM_RD_RAM  = 3'd5,
                     DM_RD_SA   = 3'd6,
                     DM_R_RESP  = 3'd7;

    always @(posedge clk) begin
        if (!aresetn) begin
            dm_st         <= DM_IDLE;
            aw_seen       <= 1'b0;
            w_seen        <= 1'b0;
            aw_q          <= 32'd0;
            w_q           <= 32'd0;
            ws_q          <= 4'd0;
            dm_awready    <= 1'b0;
            dm_wready     <= 1'b0;
            dm_bvalid     <= 1'b0;
            dm_bresp      <= RESP_OKAY;
            dm_arready    <= 1'b0;
            dm_rvalid     <= 1'b0;
            dm_rresp      <= RESP_OKAY;
            dm_rdata      <= 32'd0;
            console_valid <= 1'b0;
            console_data  <= 8'd0;
            sa_awaddr     <= 12'd0;
            sa_awvalid    <= 1'b0;
            sa_wdata      <= 32'd0;
            sa_wstrb      <= 4'd0;
            sa_wvalid     <= 1'b0;
            sa_bready     <= 1'b0;
            sa_araddr     <= 12'd0;
            sa_arvalid    <= 1'b0;
            sa_rready     <= 1'b0;
        end else begin
            dm_awready    <= 1'b0;
            dm_wready     <= 1'b0;
            dm_arready    <= 1'b0;
            console_valid <= 1'b0;

            case (dm_st)
                DM_IDLE: begin
                    // Accept AW and W independently in either order
                    if (!aw_seen && dm_awvalid) begin
                        dm_awready <= 1'b1;
                        aw_seen    <= 1'b1;
                        aw_q       <= dm_awaddr;
                    end
                    if (!w_seen && dm_wvalid) begin
                        dm_wready <= 1'b1;
                        w_seen    <= 1'b1;
                        w_q       <= dm_wdata;
                        ws_q      <= dm_wstrb;
                    end
                    if (aw_seen && w_seen) begin
                        aw_seen <= 1'b0;
                        w_seen  <= 1'b0;
                        dm_st   <= DM_WR_DEC;
                    end else if (!aw_seen && !w_seen && !dm_awvalid && !dm_wvalid && dm_arvalid) begin
                        dm_arready <= 1'b1;
                        if (dm_araddr[31:16] == 16'h8000) begin
                            dm_st <= DM_RD_RAM;
                        end else if (dm_araddr == 32'h1000_1000) begin
                            dm_rdata  <= perf_cycles[31:0];
                            dm_rresp  <= RESP_OKAY;
                            dm_rvalid <= 1'b1;
                            dm_st     <= DM_R_RESP;
                        end else if (dm_araddr == 32'h1000_1004) begin
                            dm_rdata  <= perf_cycles[63:32];
                            dm_rresp  <= RESP_OKAY;
                            dm_rvalid <= 1'b1;
                            dm_st     <= DM_R_RESP;
                        end else if (dm_araddr[31:12] == 20'h20000) begin
                            sa_araddr  <= dm_araddr[11:0];
                            sa_arvalid <= 1'b1;
                            sa_rready  <= 1'b1;
                            dm_st      <= DM_RD_SA;
                        end else begin
                            dm_rdata  <= 32'hDEAD_BEEF;
                            dm_rresp  <= RESP_SLVERR;
                            dm_rvalid <= 1'b1;
                            dm_st     <= DM_R_RESP;
                        end
                    end
                end

                DM_WR_DEC: begin
                    if (dm_wr_ram) begin
                        dm_bresp  <= RESP_OKAY;
                        dm_bvalid <= 1'b1;
                        dm_st     <= DM_B_RESP;
                    end else if (dm_wr_console) begin
                        console_valid <= 1'b1;
                        console_data  <= w_q[7:0];
                        dm_bresp      <= RESP_OKAY;
                        dm_bvalid     <= 1'b1;
                        dm_st         <= DM_B_RESP;
                    end else if (dm_wr_sa) begin
                        sa_awaddr  <= aw_q[11:0];
                        sa_awvalid <= 1'b1;
                        sa_wdata   <= w_q;
                        sa_wstrb   <= ws_q;
                        sa_wvalid  <= 1'b1;
                        sa_bready  <= 1'b1;
                        dm_st      <= DM_WR_SA;
                    end else begin
                        dm_bresp  <= RESP_SLVERR;
                        dm_bvalid <= 1'b1;
                        dm_st     <= DM_B_RESP;
                    end
                end

                DM_WR_SA: begin
                    if (sa_awvalid && sa_awready) sa_awvalid <= 1'b0;
                    if (sa_wvalid  && sa_wready)  sa_wvalid  <= 1'b0;
                    if ((!sa_awvalid || sa_awready) && (!sa_wvalid || sa_wready))
                        dm_st <= DM_WR_SA_B;
                end

                DM_WR_SA_B: begin
                    if (sa_bvalid && sa_bready) begin
                        sa_bready <= 1'b0;
                        dm_bresp  <= sa_bresp;
                        dm_bvalid <= 1'b1;
                        dm_st     <= DM_B_RESP;
                    end
                end

                DM_B_RESP: begin
                    if (dm_bvalid && dm_bready) begin
                        dm_bvalid <= 1'b0;
                        dm_st     <= DM_IDLE;
                    end
                end

                DM_RD_RAM: begin
                    dm_rdata  <= ram_b_rdata;
                    dm_rresp  <= RESP_OKAY;
                    dm_rvalid <= 1'b1;
                    dm_st     <= DM_R_RESP;
                end

                DM_RD_SA: begin
                    if (sa_arvalid && sa_arready) sa_arvalid <= 1'b0;
                    if (sa_rvalid && sa_rready) begin
                        sa_rready <= 1'b0;
                        dm_rdata  <= sa_rdata;
                        dm_rresp  <= sa_rresp;
                        dm_rvalid <= 1'b1;
                        dm_st     <= DM_R_RESP;
                    end
                end

                DM_R_RESP: begin
                    if (dm_rvalid && dm_rready) begin
                        dm_rvalid <= 1'b0;
                        dm_st     <= DM_IDLE;
                    end
                end

                default: dm_st <= DM_IDLE;
            endcase
        end
    end
endmodule
