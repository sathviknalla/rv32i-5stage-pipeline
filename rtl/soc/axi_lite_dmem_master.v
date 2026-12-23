`timescale 1ns/1ps

// AXI4-Lite Read/Write Master Adapter for rv32i_core_bus data port
// Rules:
//   - Active-low reset (aresetn)
//   - One outstanding transaction at a time
//   - VALID and payload never change or drop before READY
//   - AW and W asserted together and allowed to complete in EITHER order
//   - A store reports dmem_ready=1 ONLY after BVALID && BREADY
//   - Sticky bus_error set on SLVERR (2'b10) or DECERR (2'b11)
module axi_lite_dmem_master (
    input  wire        aclk,
    input  wire        aresetn,

    // Core dmem valid/ready interface
    input  wire        dmem_valid,
    output reg         dmem_ready,
    input  wire [31:0] dmem_addr,
    input  wire        dmem_we,
    input  wire [3:0]  dmem_wstrb,
    input  wire [31:0] dmem_wdata,
    output reg  [31:0] dmem_rdata,

    // Sticky error flag (set on SLVERR/DECERR)
    output reg         bus_error,

    // AXI4-Lite Master Write Address Channel
    output reg  [31:0] m_axi_awaddr,
    output wire [2:0]  m_axi_awprot,
    output reg         m_axi_awvalid,
    input  wire        m_axi_awready,

    // AXI4-Lite Master Write Data Channel
    output reg  [31:0] m_axi_wdata,
    output reg  [3:0]  m_axi_wstrb,
    output reg         m_axi_wvalid,
    input  wire        m_axi_wready,

    // AXI4-Lite Master Write Response Channel
    input  wire [1:0]  m_axi_bresp,
    input  wire        m_axi_bvalid,
    output reg         m_axi_bready,

    // AXI4-Lite Master Read Address Channel
    output reg  [31:0] m_axi_araddr,
    output wire [2:0]  m_axi_arprot,
    output reg         m_axi_arvalid,
    input  wire        m_axi_arready,

    // AXI4-Lite Master Read Data Channel
    input  wire [31:0] m_axi_rdata,
    input  wire [1:0]  m_axi_rresp,
    input  wire        m_axi_rvalid,
    output reg         m_axi_rready
);
    assign m_axi_awprot = 3'b000;
    assign m_axi_arprot = 3'b000;

    localparam [2:0] ST_IDLE   = 3'd0,
                     ST_AW_W   = 3'd1,
                     ST_B      = 3'd2,
                     ST_AR     = 3'd3,
                     ST_R      = 3'd4,
                     ST_RESP   = 3'd5;

    reg [2:0] state;

    wire aw_done_now = !m_axi_awvalid || m_axi_awready;
    wire w_done_now  = !m_axi_wvalid  || m_axi_wready;

    always @(posedge aclk) begin
        if (!aresetn) begin
            state         <= ST_IDLE;
            dmem_ready    <= 1'b0;
            dmem_rdata    <= 32'd0;
            bus_error     <= 1'b0;
            m_axi_awaddr  <= 32'd0;
            m_axi_awvalid <= 1'b0;
            m_axi_wdata   <= 32'd0;
            m_axi_wstrb   <= 4'd0;
            m_axi_wvalid  <= 1'b0;
            m_axi_bready  <= 1'b0;
            m_axi_araddr  <= 32'd0;
            m_axi_arvalid <= 1'b0;
            m_axi_rready  <= 1'b0;
        end else begin
            dmem_ready <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if (dmem_valid) begin
                        if (dmem_we) begin
                            m_axi_awaddr  <= dmem_addr;
                            m_axi_awvalid <= 1'b1;
                            m_axi_wdata   <= dmem_wdata;
                            m_axi_wstrb   <= dmem_wstrb;
                            m_axi_wvalid  <= 1'b1;
                            state         <= ST_AW_W;
                        end else begin
                            m_axi_araddr  <= dmem_addr;
                            m_axi_arvalid <= 1'b1;
                            state         <= ST_AR;
                        end
                    end
                end

                ST_AW_W: begin
                    if (m_axi_awvalid && m_axi_awready) m_axi_awvalid <= 1'b0;
                    if (m_axi_wvalid  && m_axi_wready)  m_axi_wvalid  <= 1'b0;
                    if (aw_done_now && w_done_now) begin
                        m_axi_bready <= 1'b1;
                        state        <= ST_B;
                    end
                end

                ST_B: begin
                    if (m_axi_bvalid && m_axi_bready) begin
                        m_axi_bready <= 1'b0;
                        dmem_ready   <= 1'b1;
                        if (m_axi_bresp[1]) bus_error <= 1'b1; // SLVERR or DECERR
                        state        <= ST_RESP;
                    end
                end

                ST_AR: begin
                    if (m_axi_arvalid && m_axi_arready) begin
                        m_axi_arvalid <= 1'b0;
                        m_axi_rready  <= 1'b1;
                        state         <= ST_R;
                    end
                end

                ST_R: begin
                    if (m_axi_rvalid && m_axi_rready) begin
                        m_axi_rready <= 1'b0;
                        dmem_rdata   <= m_axi_rdata;
                        dmem_ready   <= 1'b1;
                        if (m_axi_rresp[1]) bus_error <= 1'b1; // SLVERR or DECERR
                        state        <= ST_RESP;
                    end
                end

                ST_RESP: begin
                    // 1-cycle gap so core retires/updates dmem_valid after seeing dmem_ready=1
                    state <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
