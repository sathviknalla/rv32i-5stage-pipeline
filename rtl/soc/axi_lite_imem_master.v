`timescale 1ns/1ps

// AXI4-Lite Read-Only Master Adapter for rv32i_core_bus instruction port
// Rules:
//   - Active-low reset (aresetn)
//   - One outstanding transaction at a time
//   - VALID and address/payload never change or drop before READY
//   - Sticky bus_error set on SLVERR (2'b10) or DECERR (2'b11)
module axi_lite_imem_master (
    input  wire        aclk,
    input  wire        aresetn,

    // Core imem valid/ready interface
    input  wire        imem_valid,
    output reg         imem_ready,
    input  wire [31:0] imem_addr,
    output reg  [31:0] imem_rdata,

    // Sticky error flag (set on SLVERR/DECERR)
    output reg         bus_error,

    // AXI4-Lite Master Read Channels
    output reg  [31:0] m_axi_araddr,
    output wire [2:0]  m_axi_arprot,
    output reg         m_axi_arvalid,
    input  wire        m_axi_arready,

    input  wire [31:0] m_axi_rdata,
    input  wire [1:0]  m_axi_rresp,
    input  wire        m_axi_rvalid,
    output reg         m_axi_rready
);
    assign m_axi_arprot = 3'b100; // Instruction access

    localparam [1:0] ST_IDLE = 2'd0,
                     ST_AR   = 2'd1,
                     ST_R    = 2'd2,
                     ST_RESP = 2'd3;

    reg [1:0] state;

    always @(posedge aclk) begin
        if (!aresetn) begin
            state         <= ST_IDLE;
            imem_ready    <= 1'b0;
            imem_rdata    <= 32'h0000_0013;
            bus_error     <= 1'b0;
            m_axi_araddr  <= 32'd0;
            m_axi_arvalid <= 1'b0;
            m_axi_rready  <= 1'b0;
        end else begin
            imem_ready <= 1'b0;

            case (state)
                ST_IDLE: begin
                    if (imem_valid) begin
                        m_axi_araddr  <= imem_addr;
                        m_axi_arvalid <= 1'b1;
                        state         <= ST_AR;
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
                        imem_rdata   <= m_axi_rdata;
                        imem_ready   <= 1'b1;
                        if (m_axi_rresp[1]) bus_error <= 1'b1; // SLVERR or DECERR
                        state        <= ST_RESP;
                    end
                end

                ST_RESP: begin
                    // 1-cycle gap so core drops/updates imem_valid after seeing imem_ready=1
                    state <= ST_IDLE;
                end

                default: state <= ST_IDLE;
            endcase
        end
    end
endmodule
