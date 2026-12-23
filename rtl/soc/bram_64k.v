`timescale 1ns/1ps

// 64 KB True Dual-Port Synchronous Byte-Enable RAM (16,384 x 32-bit words)
// Written in Vivado BRAM inference style:
//   - Port A: read-only instruction fetch
//   - Port B: read/write data access with 4-bit byte write enable
module bram_64k #(
    parameter integer WORDS   = 16384,
    parameter         INIT_FILE = ""
)(
    input  wire        clk,

    // Port A (Instruction fetch, read-only)
    input  wire        a_en,
    input  wire [13:0] a_addr,
    output reg  [31:0] a_rdata,

    // Port B (Data read/write with byte strobes)
    input  wire        b_en,
    input  wire [3:0]  b_we,
    input  wire [13:0] b_addr,
    input  wire [31:0] b_wdata,
    output reg  [31:0] b_rdata
);
    (* ram_style = "block" *) reg [31:0] mem [0:WORDS-1];

    initial begin
        if (INIT_FILE != "") begin
            $readmemh(INIT_FILE, mem);
        end
    end

    // Port A: synchronous read
    always @(posedge clk) begin
        if (a_en) begin
            a_rdata <= mem[a_addr];
        end
    end

    // Port B: synchronous byte-enabled write + read-first
    always @(posedge clk) begin
        if (b_en) begin
            if (b_we[0]) mem[b_addr][7:0]   <= b_wdata[7:0];
            if (b_we[1]) mem[b_addr][15:8]  <= b_wdata[15:8];
            if (b_we[2]) mem[b_addr][23:16] <= b_wdata[23:16];
            if (b_we[3]) mem[b_addr][31:24] <= b_wdata[31:24];
            b_rdata <= mem[b_addr];
        end
    end
endmodule
