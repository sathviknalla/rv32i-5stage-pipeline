`timescale 1ns / 1ps

module instr_mem(
    input [31:0] addr,
    output [31:0] instr
);
    reg [31:0] ram [0:1023];
    initial $readmemh("imem.mem", ram);
    assign instr = ram[addr[11:2]];
endmodule
