`timescale 1ns/1ps

// AXI4-Lite Slave Wrapper for 4x4 INT8 Sparse Systolic Array Accelerator
// Base address (in SoC): 0x2000_0000 (4 KB window)
// Reset: active-low aresetn (inverted to active-high rst for systolic_array)
//
// Register map (byte offset):
//   0x00 CTRL       (W)     : bit 0 = start (ignored while busy)
//   0x04 STATUS     (R/W1C) : bit 0 = busy, bit 1 = done (sticky; write 1 to clear)
//   0x08 SHIFT      (RW)    : bits [4:0] = requantize shift (0..31)
//   0x0C SKIP_COUNT (R)     : zero-gated MAC count
//   0x10 CYCLES     (R)     : run cycles (12 for 4x4)
//   0x40..0x4C A0..A3 (RW)  : one 4-byte row of A per word
//   0x50..0x5C B0..B3 (RW)  : one 4-byte column of B per word
//   0x80..0x8C C0..C3 (R)   : one 4-byte row of C per word

module axi_systolic_wrapper #(
    parameter N = 4,
    parameter K = 4,
    parameter GATE = 1
)(
    input  wire        aclk,
    input  wire        aresetn,

    // AXI4-Lite Write Address Channel
    input  wire [11:0] s_axi_awaddr,
    input  wire        s_axi_awvalid,
    output reg         s_axi_awready,

    // AXI4-Lite Write Data Channel
    input  wire [31:0] s_axi_wdata,
    input  wire [3:0]  s_axi_wstrb,
    input  wire        s_axi_wvalid,
    output reg         s_axi_wready,

    // AXI4-Lite Write Response Channel
    output reg  [1:0]  s_axi_bresp,
    output reg         s_axi_bvalid,
    input  wire        s_axi_bready,

    // AXI4-Lite Read Address Channel
    input  wire [11:0] s_axi_araddr,
    input  wire        s_axi_arvalid,
    output reg         s_axi_arready,

    // AXI4-Lite Read Data Channel
    output reg  [31:0] s_axi_rdata,
    output reg  [1:0]  s_axi_rresp,
    output reg         s_axi_rvalid,
    input  wire        s_axi_rready
);

    localparam [1:0] RESP_OKAY   = 2'b00;
    localparam [1:0] RESP_SLVERR = 2'b10;

    wire rst = ~aresetn;

    // Register state
    reg [31:0] reg_a [0:3];
    reg [31:0] reg_b [0:3];
    reg [4:0]  reg_shift;
    reg        busy;
    reg        done_sticky;
    reg        start_pulse;

    wire [127:0] act_in_flat = {reg_a[3], reg_a[2], reg_a[1], reg_a[0]};
    wire [127:0] wgt_in_flat = {reg_b[3], reg_b[2], reg_b[1], reg_b[0]};
    wire [127:0] c_out_flat;
    wire [15:0]  skip_count;
    wire         sa_done;
    wire [15:0]  total_cycles;

    systolic_array #(
        .N(N), .K(K), .GATE(GATE)
    ) u_sa (
        .clk(aclk),
        .rst(rst),
        .start(start_pulse),
        .act_in(act_in_flat),
        .wgt_in(wgt_in_flat),
        .shift_amt(reg_shift),
        .c_out(c_out_flat),
        .skip_count(skip_count),
        .done(sa_done),
        .total_cycles(total_cycles)
    );

    // Latch AW and W independently (accept in either order)
    reg        aw_seen, w_seen;
    reg [11:0] aw_addr_q;
    reg [31:0] w_data_q;
    reg [3:0]  w_strb_q;

    function [31:0] apply_wstrb(input [31:0] cur, input [31:0] nw, input [3:0] strb);
        begin
            apply_wstrb[7:0]   = strb[0] ? nw[7:0]   : cur[7:0];
            apply_wstrb[15:8]  = strb[1] ? nw[15:8]  : cur[15:8];
            apply_wstrb[23:16] = strb[2] ? nw[23:16] : cur[23:16];
            apply_wstrb[31:24] = strb[3] ? nw[31:24] : cur[31:24];
        end
    endfunction

    wire [11:0] wr_off = aw_addr_q;
    integer i;

    always @(posedge aclk) begin
        if (!aresetn) begin
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_bvalid  <= 1'b0;
            s_axi_bresp   <= RESP_OKAY;
            s_axi_arready <= 1'b0;
            s_axi_rvalid  <= 1'b0;
            s_axi_rresp   <= RESP_OKAY;
            s_axi_rdata   <= 32'd0;

            aw_seen <= 1'b0;
            w_seen  <= 1'b0;
            aw_addr_q <= 12'd0;
            w_data_q  <= 32'd0;
            w_strb_q  <= 4'd0;

            reg_shift   <= 5'd0;
            busy        <= 1'b0;
            done_sticky <= 1'b0;
            start_pulse <= 1'b0;
            for (i = 0; i < 4; i = i + 1) begin
                reg_a[i] <= 32'd0;
                reg_b[i] <= 32'd0;
            end
        end else begin
            start_pulse   <= 1'b0;
            s_axi_awready <= 1'b0;
            s_axi_wready  <= 1'b0;
            s_axi_arready <= 1'b0;

            // Write response handshake completion
            if (s_axi_bvalid && s_axi_bready) begin
                s_axi_bvalid <= 1'b0;
            end

            // Independent AW capture
            if (!aw_seen && s_axi_awvalid && !s_axi_bvalid) begin
                s_axi_awready <= 1'b1;
                aw_seen       <= 1'b1;
                aw_addr_q     <= s_axi_awaddr;
            end

            // Independent W capture
            if (!w_seen && s_axi_wvalid && !s_axi_bvalid) begin
                s_axi_wready <= 1'b1;
                w_seen       <= 1'b1;
                w_data_q     <= s_axi_wdata;
                w_strb_q     <= s_axi_wstrb;
            end

            // Execute write ONLY after both AW and W have been accepted
            if (aw_seen && w_seen && !s_axi_bvalid) begin
                aw_seen      <= 1'b0;
                w_seen       <= 1'b0;
                s_axi_bvalid <= 1'b1;
                s_axi_bresp  <= RESP_OKAY;

                case (wr_off & 12'hFFC)
                    12'h000: begin // CTRL
                        if (w_strb_q[0] && w_data_q[0] && !busy) begin
                            start_pulse <= 1'b1;
                            busy        <= 1'b1;
                            done_sticky <= 1'b0;
                        end
                    end
                    12'h004: begin // STATUS (W1C bit 1 = done)
                        if (w_strb_q[0] && w_data_q[1]) begin
                            done_sticky <= 1'b0;
                        end
                    end
                    12'h008: begin // SHIFT (ignored while busy)
                        if (!busy && w_strb_q[0]) reg_shift <= w_data_q[4:0];
                    end
                    12'h040: if (!busy) reg_a[0] <= apply_wstrb(reg_a[0], w_data_q, w_strb_q);
                    12'h044: if (!busy) reg_a[1] <= apply_wstrb(reg_a[1], w_data_q, w_strb_q);
                    12'h048: if (!busy) reg_a[2] <= apply_wstrb(reg_a[2], w_data_q, w_strb_q);
                    12'h04C: if (!busy) reg_a[3] <= apply_wstrb(reg_a[3], w_data_q, w_strb_q);
                    12'h050: if (!busy) reg_b[0] <= apply_wstrb(reg_b[0], w_data_q, w_strb_q);
                    12'h054: if (!busy) reg_b[1] <= apply_wstrb(reg_b[1], w_data_q, w_strb_q);
                    12'h058: if (!busy) reg_b[2] <= apply_wstrb(reg_b[2], w_data_q, w_strb_q);
                    12'h05C: if (!busy) reg_b[3] <= apply_wstrb(reg_b[3], w_data_q, w_strb_q);
                    default: s_axi_bresp <= RESP_SLVERR;
                endcase
            end

            // Read response handshake
            if (s_axi_rvalid && s_axi_rready) begin
                s_axi_rvalid <= 1'b0;
            end

            if (s_axi_arvalid && !s_axi_arready && !s_axi_rvalid) begin
                s_axi_arready <= 1'b1;
            end

            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid  <= 1'b1;
                s_axi_rresp   <= RESP_OKAY;
                case (s_axi_araddr & 12'hFFC)
                    12'h004: s_axi_rdata <= {30'd0, done_sticky, busy};
                    12'h008: s_axi_rdata <= {27'd0, reg_shift};
                    12'h00C: s_axi_rdata <= {16'd0, skip_count};
                    12'h010: s_axi_rdata <= {16'd0, total_cycles};
                    12'h040: s_axi_rdata <= reg_a[0];
                    12'h044: s_axi_rdata <= reg_a[1];
                    12'h048: s_axi_rdata <= reg_a[2];
                    12'h04C: s_axi_rdata <= reg_a[3];
                    12'h050: s_axi_rdata <= reg_b[0];
                    12'h054: s_axi_rdata <= reg_b[1];
                    12'h058: s_axi_rdata <= reg_b[2];
                    12'h05C: s_axi_rdata <= reg_b[3];
                    12'h080: s_axi_rdata <= c_out_flat[31:0];
                    12'h084: s_axi_rdata <= c_out_flat[63:32];
                    12'h088: s_axi_rdata <= c_out_flat[95:64];
                    12'h08C: s_axi_rdata <= c_out_flat[127:96];
                    default: begin
                        s_axi_rdata <= 32'hDEAD_BEEF;
                        s_axi_rresp <= RESP_SLVERR;
                    end
                endcase
            end

            // Priority: if sa_done fires in the same cycle as a W1C clear, SET wins
            if (sa_done) begin
                busy        <= 1'b0;
                done_sticky <= 1'b1;
            end
        end
    end

endmodule
