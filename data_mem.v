`timescale 1ns / 1ps

module data_mem(
    input clk,
    input [31:0] addr,
    input [31:0] write_data,
    input mem_write,
    input mem_read,
    input [2:0] funct3,
    output reg [31:0] read_data,
    output reg [31:0] test_result
);
    reg [31:0] ram [0:1023];
    initial begin
        $readmemh("dmem.mem", ram);
        test_result = 32'd0;
    end

    wire [29:0] word_addr = addr[31:2];

    always @(posedge clk) begin
        if (mem_write) begin
            if (addr == 32'h00000FFC) begin
                test_result <= write_data;
            end else begin
                case (funct3[1:0])
                    2'b00: begin
                        if (addr[1:0] == 2'b00) ram[word_addr][7:0]   <= write_data[7:0];
                        if (addr[1:0] == 2'b01) ram[word_addr][15:8]  <= write_data[7:0];
                        if (addr[1:0] == 2'b10) ram[word_addr][23:16] <= write_data[7:0];
                        if (addr[1:0] == 2'b11) ram[word_addr][31:24] <= write_data[7:0];
                    end
                    2'b01: begin
                        if (addr[1] == 1'b0) ram[word_addr][15:0]  <= write_data[15:0];
                        if (addr[1] == 1'b1) ram[word_addr][31:16] <= write_data[15:0];
                    end
                    2'b10: ram[word_addr] <= write_data;
                    default: ;
                endcase
            end
        end
    end

    always @(*) begin
        if (mem_read) begin
            case (funct3)
                3'b000: begin // LB
                    if (addr[1:0] == 2'b00)      read_data = {{24{ram[word_addr][7]}},  ram[word_addr][7:0]};
                    else if (addr[1:0] == 2'b01) read_data = {{24{ram[word_addr][15]}}, ram[word_addr][15:8]};
                    else if (addr[1:0] == 2'b10) read_data = {{24{ram[word_addr][23]}}, ram[word_addr][23:16]};
                    else                         read_data = {{24{ram[word_addr][31]}}, ram[word_addr][31:24]};
                end
                3'b001: begin // LH
                    if (addr[1] == 1'b0) read_data = {{16{ram[word_addr][15]}}, ram[word_addr][15:0]};
                    else                 read_data = {{16{ram[word_addr][31]}}, ram[word_addr][31:16]};
                end
                3'b010: read_data = ram[word_addr]; // LW
                3'b100: begin // LBU
                    if (addr[1:0] == 2'b00)      read_data = {24'd0, ram[word_addr][7:0]};
                    else if (addr[1:0] == 2'b01) read_data = {24'd0, ram[word_addr][15:8]};
                    else if (addr[1:0] == 2'b10) read_data = {24'd0, ram[word_addr][23:16]};
                    else                         read_data = {24'd0, ram[word_addr][31:24]};
                end
                3'b101: begin // LHU
                    if (addr[1] == 1'b0) read_data = {16'd0, ram[word_addr][15:0]};
                    else                 read_data = {16'd0, ram[word_addr][31:16]};
                end
                default: read_data = 32'd0;
            endcase
        end else begin
            read_data = 32'd0;
        end
    end
endmodule
