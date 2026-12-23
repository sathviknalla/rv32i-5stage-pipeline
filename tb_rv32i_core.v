`timescale 1ns / 1ps

module tb_rv32i_core();

    reg clk;
    reg rst;
    wire [31:0] test_result;

    wire [31:0] pc_if, instr_if;
    wire [31:0] alu_result_mem, write_data_mem;
    wire MemWrite_mem, MemRead_mem;
    wire [2:0] funct3_mem;
    wire [31:0] mem_read_data_mem;
    wire commit_valid;
    wire [31:0] commit_pc, commit_instr, commit_rd_data;
    wire [4:0]  commit_rd;
    wire [31:0] commit_mem_addr, commit_mem_wdata;
    wire [3:0]  commit_mem_wmask;

    integer cycle_count;

    instr_mem IMEM(
        .addr(pc_if), .instr(instr_if)
    );

    data_mem DMEM(
        .clk(clk), .addr(alu_result_mem), .write_data(write_data_mem),
        .mem_write(MemWrite_mem), .mem_read(MemRead_mem), .funct3(funct3_mem),
        .read_data(mem_read_data_mem), .test_result(test_result)
    );

    rv32i_core uut(
        .clk(clk),
        .rst(rst),
        .pc_if(pc_if),
        .instr_if(instr_if),
        .alu_result_mem(alu_result_mem),
        .write_data_mem(write_data_mem),
        .MemWrite_mem(MemWrite_mem),
        .MemRead_mem(MemRead_mem),
        .funct3_mem(funct3_mem),
        .mem_read_data_mem(mem_read_data_mem),
        .commit_valid(commit_valid),
        .commit_pc(commit_pc),
        .commit_instr(commit_instr),
        .commit_rd(commit_rd),
        .commit_rd_data(commit_rd_data),
        .commit_mem_addr(commit_mem_addr),
        .commit_mem_wdata(commit_mem_wdata),
        .commit_mem_wmask(commit_mem_wmask)
    );

    always #5 clk = ~clk;

    initial begin
        clk = 0;
        rst = 1;
        cycle_count = 0;
        #20 rst = 0;
    end

    always @(posedge clk) begin
        if (!rst) begin
            cycle_count <= cycle_count + 1;
            if (test_result == 32'd1) begin
                $display("========================================================");
                $display("PASS: All 58 RV32I checks passed in %0d cycles.", cycle_count);
                $display("========================================================");
                $finish;
            end else if (test_result != 32'd0) begin
                $display("========================================================");
                $display("FAIL: Test ID %0d failed at cycle %0d (code=%0d).",
                         test_result >> 1, cycle_count, test_result);
                $display("========================================================");
                $fatal(1);
            end
        end
    end

    // Timeout
    initial begin
        #10000;
        $display("FAIL: Timeout reached before test completion (pc=0x%08h).", pc_if);
        $fatal(1);
    end

endmodule
