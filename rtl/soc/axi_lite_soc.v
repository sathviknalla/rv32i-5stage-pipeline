// UNUSED LEGACY DRAFT — superseded by rtl/soc/rv32i_soc.v (kept only for reference).
// Do not synthesize or test this file; use rtl/soc/rv32i_soc.v instead.
`timescale 1ns/1ps

// AXI4-Lite SoC Top:
//   rv32i_core_bus (imem + dmem valid/ready)
//     -> 64 KB RAM       @ 0x8000_0000
//     -> UART            @ 0x1000_0000
//     -> 64-bit Timer    @ 0x1000_1000
//     -> AXI4-Lite Systolic Accelerator @ 0x2000_0000 (4x4, GATE=1, 12 cyc)

module axi_lite_soc #(
    parameter integer RAM_WORDS = 16384 // 64 KB
)(
    input  wire        clk,
    input  wire        aresetn,

    // Testbench observability
    output wire        uart_tx_valid,
    output wire [7:0]  uart_tx_byte,
    output wire        halt_valid,
    output wire [31:0] halt_code,
    output wire [63:0] perf_cycles,
    output wire [63:0] perf_retired,
    output wire [31:0] axi_proto_errors
);
    wire rst = ~aresetn;

    // Core bus ports
    wire        imem_valid, imem_ready;
    wire [31:0] imem_addr;
    reg  [31:0] imem_rdata;

    wire        dmem_valid, dmem_ready, dmem_we;
    wire [31:0] dmem_addr, dmem_wdata;
    wire [3:0]  dmem_wstrb;
    reg  [31:0] dmem_rdata;

    wire        commit_valid;
    wire [31:0] commit_pc, commit_instr, commit_rd_data, commit_mem_addr, commit_mem_wdata;
    wire [4:0]  commit_rd;
    wire [3:0]  commit_mem_wmask;
    wire [63:0] perf_lu_stalls, perf_br_flushes, perf_imem_waits, perf_dmem_waits;

    rv32i_core_bus #(
        .RESET_PC(32'h8000_0000),
        .FIX_LOAD_USE(1)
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

    // 64 KB RAM @ 0x8000_0000 (word-addressed, accessible via $readmemh in TB)
    reg [31:0] ram [0:RAM_WORDS-1];

    wire sel_ram   = (dmem_addr[31:16] == 16'h8000);
    wire sel_uart  = (dmem_addr[31:12] == 20'h10000);
    wire sel_timer = (dmem_addr[31:12] == 20'h10001);
    wire sel_sa    = (dmem_addr[31:12] == 20'h20000);

    // Instruction fetch (1-cycle ready from unified RAM)
    assign imem_ready = !rst;
    always @(*) begin
        if (imem_addr[31:16] == 16'h8000)
            imem_rdata = ram[imem_addr[15:2]];
        else
            imem_rdata = 32'h0000_0013;
    end

    // UART & Halt detection
    reg        uart_tx_v_q;
    reg [7:0]  uart_tx_b_q;
    reg        halt_v_q;
    reg [31:0] halt_c_q;
    assign uart_tx_valid = uart_tx_v_q;
    assign uart_tx_byte  = uart_tx_b_q;
    assign halt_valid    = halt_v_q;
    assign halt_code     = halt_c_q;

    // AXI4-Lite bridge signals to systolic accelerator
    reg  [11:0] sa_awaddr;
    reg         sa_awvalid;
    wire        sa_awready;
    reg  [31:0] sa_wdata;
    reg  [3:0]  sa_wstrb;
    reg         sa_wvalid;
    wire        sa_wready;
    wire [1:0]  sa_bresp;
    wire        sa_bvalid;
    reg         sa_bready;
    reg  [11:0] sa_araddr;
    reg         sa_arvalid;
    wire        sa_arready;
    wire [31:0] sa_rdata;
    wire [1:0]  sa_rresp;
    wire        sa_rvalid;
    reg         sa_rready;

    axi_systolic_wrapper #(.N(4), .K(4), .GATE(1)) u_sa_axi (
        .aclk(clk), .aresetn(aresetn),
        .s_axi_awaddr(sa_awaddr), .s_axi_awvalid(sa_awvalid), .s_axi_awready(sa_awready),
        .s_axi_wdata(sa_wdata), .s_axi_wstrb(sa_wstrb), .s_axi_wvalid(sa_wvalid), .s_axi_wready(sa_wready),
        .s_axi_bresp(sa_bresp), .s_axi_bvalid(sa_bvalid), .s_axi_bready(sa_bready),
        .s_axi_araddr(sa_araddr), .s_axi_arvalid(sa_arvalid), .s_axi_arready(sa_arready),
        .s_axi_rdata(sa_rdata), .s_axi_rresp(sa_rresp), .s_axi_rvalid(sa_rvalid), .s_axi_rready(sa_rready)
    );

    // AXI4-Lite master bridge FSM for accelerator accesses
    localparam [2:0] AXI_IDLE = 3'd0, AXI_WR_SEND = 3'd1, AXI_WR_RESP = 3'd2,
                     AXI_RD_ADDR = 3'd3, AXI_RD_DATA = 3'd4, AXI_DONE = 3'd5;
    reg [2:0]  axi_state;
    reg [31:0] sa_rdata_q;
    reg [31:0] proto_err_cnt;
    assign axi_proto_errors = proto_err_cnt;

    // Inline AXI4-Lite protocol assertion (checks VALID stability)
    reg prev_bvalid, prev_rvalid;
    always @(posedge clk) begin
        if (rst) begin
            prev_bvalid <= 1'b0;
            prev_rvalid <= 1'b0;
            proto_err_cnt <= 32'd0;
        end else begin
            if (prev_bvalid && !sa_bready && !sa_bvalid) proto_err_cnt <= proto_err_cnt + 1;
            if (prev_rvalid && !sa_rready && !sa_rvalid) proto_err_cnt <= proto_err_cnt + 1;
            prev_bvalid <= sa_bvalid;
            prev_rvalid <= sa_rvalid;
        end
    end

    // Ready/rdata mux
    wire sa_dmem_ready = (axi_state == AXI_DONE);
    assign dmem_ready = !rst && (sel_sa ? sa_dmem_ready : 1'b1);

    always @(*) begin
        dmem_rdata = 32'd0;
        if (sel_ram)        dmem_rdata = ram[dmem_addr[15:2]];
        else if (sel_uart)  dmem_rdata = (dmem_addr[11:0] == 12'h004) ? 32'd1 : 32'd0;
        else if (sel_timer) dmem_rdata = (dmem_addr[2] == 1'b0) ? perf_cycles[31:0] : perf_cycles[63:32];
        else if (sel_sa)    dmem_rdata = sa_rdata_q;
    end

    // Synchronous RAM/UART/Halt writes + AXI4-Lite bridge FSM
    always @(posedge clk) begin
        if (rst) begin
            uart_tx_v_q <= 1'b0;
            uart_tx_b_q <= 8'd0;
            halt_v_q    <= 1'b0;
            halt_c_q    <= 32'd0;
            axi_state   <= AXI_IDLE;
            sa_awaddr <= 0; sa_awvalid <= 0;
            sa_wdata  <= 0; sa_wstrb   <= 0; sa_wvalid <= 0;
            sa_bready <= 0;
            sa_araddr <= 0; sa_arvalid <= 0;
            sa_rready <= 0;
            sa_rdata_q <= 0;
        end else begin
            uart_tx_v_q <= 1'b0;
            halt_v_q    <= 1'b0;

            if (dmem_valid && !sel_sa && dmem_we) begin
                if (sel_ram) begin
                    if (dmem_wstrb[0]) ram[dmem_addr[15:2]][7:0]   <= dmem_wdata[7:0];
                    if (dmem_wstrb[1]) ram[dmem_addr[15:2]][15:8]  <= dmem_wdata[15:8];
                    if (dmem_wstrb[2]) ram[dmem_addr[15:2]][23:16] <= dmem_wdata[23:16];
                    if (dmem_wstrb[3]) ram[dmem_addr[15:2]][31:24] <= dmem_wdata[31:24];
                end else if (sel_uart && dmem_addr[11:0] == 12'h000) begin
                    uart_tx_v_q <= 1'b1;
                    uart_tx_b_q <= dmem_wdata[7:0];
                end else if (dmem_addr == 32'h9000_0000) begin
                    halt_v_q <= 1'b1;
                    halt_c_q <= dmem_wdata;
                end
            end

            case (axi_state)
                AXI_IDLE: begin
                    if (dmem_valid && sel_sa) begin
                        if (dmem_we) begin
                            sa_awaddr  <= dmem_addr[11:0];
                            sa_awvalid <= 1'b1;
                            sa_wdata   <= dmem_wdata;
                            sa_wstrb   <= dmem_wstrb;
                            sa_wvalid  <= 1'b1;
                            sa_bready  <= 1'b1;
                            axi_state  <= AXI_WR_SEND;
                        end else begin
                            sa_araddr  <= dmem_addr[11:0];
                            sa_arvalid <= 1'b1;
                            sa_rready  <= 1'b1;
                            axi_state  <= AXI_RD_ADDR;
                        end
                    end
                end
                AXI_WR_SEND: begin
                    if (sa_awvalid && sa_awready) sa_awvalid <= 1'b0;
                    if (sa_wvalid  && sa_wready)  sa_wvalid  <= 1'b0;
                    if ((!sa_awvalid || sa_awready) && (!sa_wvalid || sa_wready))
                        axi_state <= AXI_WR_RESP;
                end
                AXI_WR_RESP: begin
                    if (sa_bvalid && sa_bready) begin
                        sa_bready <= 1'b0;
                        axi_state <= AXI_DONE;
                    end
                end
                AXI_RD_ADDR: begin
                    if (sa_arvalid && sa_arready) begin
                        sa_arvalid <= 1'b0;
                        axi_state  <= AXI_RD_DATA;
                    end
                end
                AXI_RD_DATA: begin
                    if (sa_rvalid && sa_rready) begin
                        sa_rready  <= 1'b0;
                        sa_rdata_q <= sa_rdata;
                        axi_state  <= AXI_DONE;
                    end
                end
                AXI_DONE: begin
                    axi_state <= AXI_IDLE;
                end
                default: axi_state <= AXI_IDLE;
            endcase
        end
    end

endmodule
