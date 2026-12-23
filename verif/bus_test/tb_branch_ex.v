`timescale 1ns/1ps

// Directed branch-in-EX hazard testbench for rv32i_core_bus:
//   1. Branch after ALU result (EX/MEM forward)
//   2. Branch after load (load-use stall + MEM/WB forward)
//   3. Taken branch during memory wait (forced multi-cycle imem_ready=0)
//   4. JALR with forwarded base (EX/MEM forward)
//   5. Back-to-back branches (not-taken followed by taken, taken-to-taken)
module tb_branch_ex #(
    parameter BRANCH_IN_EX = 1,
    parameter MAX_DELAY    = 3
)();
    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg [31:0] imem [0:255];
    reg [31:0] dmem [0:255];

    wire        imem_valid, dmem_valid, dmem_we;
    wire [31:0] imem_addr, dmem_addr, dmem_wdata;
    wire [3:0]  dmem_wstrb;
    reg         imem_ready, dmem_ready;
    reg  [31:0] imem_rdata, dmem_rdata;

    wire        commit_valid;
    wire [31:0] commit_pc, commit_instr, commit_rd_data, commit_mem_addr, commit_mem_wdata;
    wire [4:0]  commit_rd;
    wire [3:0]  commit_mem_wmask;
    wire [63:0] perf_cycles, perf_retired, perf_lu_stalls, perf_br_flushes, perf_imem_waits, perf_dmem_waits;

    rv32i_core_bus #(
        .RESET_PC(32'h0000_0000),
        .FIX_LOAD_USE(1),
        .BRANCH_IN_EX(BRANCH_IN_EX)
    ) dut (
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

    // RV32I encoders
    function [31:0] R(input [6:0] f7, input [4:0] rs2, rs1, input [2:0] f3, input [4:0] rd, input [6:0] op);
        R = {f7, rs2, rs1, f3, rd, op};
    endfunction
    function [31:0] I(input [11:0] imm, input [4:0] rs1, input [2:0] f3, input [4:0] rd, input [6:0] op);
        I = {imm, rs1, f3, rd, op};
    endfunction
    function [31:0] S(input [11:0] imm, input [4:0] rs2, rs1, input [2:0] f3);
        S = {imm[11:5], rs2, rs1, f3, imm[4:0], 7'b0100011};
    endfunction
    function [31:0] B(input signed [12:0] imm, input [4:0] rs2, rs1, input [2:0] f3);
        B = {imm[12], imm[10:5], rs2, rs1, f3, imm[4:1], imm[11], 7'b1100011};
    endfunction
    function [31:0] J(input signed [20:0] imm, input [4:0] rd);
        J = {imm[20], imm[10:1], imm[11], imm[19:12], rd, 7'b1101111};
    endfunction

    integer i;
    integer seed = 77;
    integer imem_delay = 0, dmem_delay = 0;

    initial begin
        for (i = 0; i < 256; i = i + 1) begin
            imem[i] = 32'h0000_0013; // NOP
            dmem[i] = 32'd0;
        end
        // dmem[0] = 42 for load-use branch test
        dmem[0] = 32'd42;
        // dmem[1] = 0x54 (PC=0x54 = word 21) for JALR target
        dmem[1] = 32'h0000_0054;

        // Build test program (word indices):
        i = 0;
        // Test 1: Branch after ALU result (EX/MEM forwarding)
        imem[0] = I(12'd5,  5'd0, 3'b000, 5'd1, 7'b0010011); // addi x1, x0, 5
        imem[1] = I(12'd5,  5'd0, 3'b000, 5'd2, 7'b0010011); // addi x2, x0, 5
        imem[2] = R(7'b0,   5'd2, 5'd1,   3'b000, 5'd3, 7'b0110011); // add x3, x1, x2 (=10)
        imem[3] = I(12'd10, 5'd0, 3'b000, 5'd4, 7'b0010011); // addi x4, x0, 10
        // Immediately consume x4 right after ALU in branch
        imem[4] = B(13'd8,  5'd4, 5'd3,   3'b000);           // beq x3, x4, +8 (to idx 6)
        imem[5] = J(21'd120, 5'd0);                          // FAIL trap

        // Test 2: Branch after load (load-use stall + MEM/WB forward)
        imem[6] = I(12'd0,  5'd0, 3'b010, 5'd5, 7'b0000011); // lw x5, 0(x0) (=42)
        imem[7] = B(13'd8,  5'd0, 5'd5,   3'b001);           // bne x5, x0, +8 (to idx 9)
        imem[8] = J(21'd120, 5'd0);                          // FAIL trap

        // Test 3: Back-to-back branches (not-taken then taken, then taken again)
        imem[9]  = B(13'd12, 5'd4, 5'd5,  3'b000);           // beq x5(42), x4(10) -> NOT taken
        imem[10] = B(13'd8,  5'd5, 5'd4,  3'b100);           // blt x4(10), x5(42) -> TAKEN (to idx 12)
        imem[11] = J(21'd120, 5'd0);                         // FAIL trap
        imem[12] = B(13'd8,  5'd4, 5'd5,  3'b101);           // bge x5(42), x4(10) -> TAKEN (to idx 14)
        imem[13] = J(21'd120, 5'd0);                         // FAIL trap

        // Test 4: JALR with forwarded base (load -> add -> jalr)
        imem[14] = I(12'd4,  5'd0, 3'b010, 5'd6, 7'b0000011); // lw x6, 4(x0) (=0x54)
        imem[15] = I(12'd0,  5'd6, 3'b000, 5'd7, 7'b0010011); // addi x7, x6, 0 (0x54)
        imem[16] = I(12'd0,  5'd7, 3'b000, 5'd8, 7'b1100111); // jalr x8, 0(x7) -> 0x54 (idx 21), x8=0x44
        imem[17] = J(21'd120, 5'd0);                          // FAIL trap
        imem[18] = J(21'd120, 5'd0);
        imem[19] = J(21'd120, 5'd0);
        imem[20] = J(21'd120, 5'd0);

        // Check link register x8 == 0x44 (idx 17 * 4)
        imem[21] = I(12'h044, 5'd0, 3'b000, 5'd9, 7'b0010011); // addi x9, x0, 0x44
        imem[22] = B(13'd8,   5'd9, 5'd8,   3'b000);           // beq x8, x9, +8 (to idx 24)
        imem[23] = J(21'd120, 5'd0);                           // FAIL trap

        // Test 5: Taken branch with forced multi-cycle imem wait (handled by MAX_DELAY=3)
        imem[24] = B(13'd8,   5'd0, 5'd0,   3'b000);           // beq x0, x0, +8 (to idx 26)
        imem[25] = J(21'd120, 5'd0);                           // FAIL trap

        // PASS: store 1 to dmem[64] (addr 0x100)
        imem[26] = I(12'd1,   5'd0, 3'b000, 5'd10, 7'b0010011); // addi x10, x0, 1
        imem[27] = S(12'h100, 5'd10, 5'd0,  3'b010);            // sw x10, 0x100(x0)
        imem[28] = J(21'd0,   5'd0);                            // halt

        // FAIL trap at idx 35 (0x8c) -> store 2 to 0x100
        imem[35] = I(12'd2,   5'd0, 3'b000, 5'd10, 7'b0010011);
        imem[36] = S(12'h100, 5'd10, 5'd0,  3'b010);
        imem[37] = J(21'd0,   5'd0);

        if (!$value$plusargs("SEED=%d", seed)) seed = 77;
        imem_ready = 1'b0; dmem_ready = 1'b0;
        imem_rdata = 32'h0000_0013; dmem_rdata = 32'd0;
        repeat (4) @(posedge clk);
        rst = 1'b0;
    end

    always @(posedge clk) begin
        if (rst) begin
            imem_ready <= 1'b0; dmem_ready <= 1'b0;
            imem_delay <= 0; dmem_delay <= 0;
        end else begin
            if (imem_valid && !imem_ready) begin
                if (imem_delay > 0) imem_delay <= imem_delay - 1;
                else begin imem_ready <= 1'b1; imem_rdata <= imem[imem_addr[9:2]]; end
            end else if (imem_valid && imem_ready) begin
                imem_ready <= 1'b0;
                imem_delay <= (MAX_DELAY == 0) ? 0 : ({$random(seed)} % (MAX_DELAY + 1));
            end else imem_ready <= 1'b0;

            if (dmem_valid && !dmem_ready) begin
                if (dmem_delay > 0) dmem_delay <= dmem_delay - 1;
                else begin
                    dmem_ready <= 1'b1;
                    if (!dmem_we) dmem_rdata <= dmem[dmem_addr[9:2]];
                end
            end else if (dmem_valid && dmem_ready) begin
                dmem_ready <= 1'b0;
                dmem_delay <= (MAX_DELAY == 0) ? 0 : ({$random(seed)} % (MAX_DELAY + 1));
                if (dmem_we) begin
                    if (dmem_addr == 32'h0000_0100) begin
                        if (dmem_wdata == 32'd1) begin
                            $display("PASS: tb_branch_ex (BRANCH_IN_EX=%0d MAX_DELAY=%0d) cycles=%0d retired=%0d lu_stalls=%0d br_flushes=%0d imem_waits=%0d dmem_waits=%0d",
                                     BRANCH_IN_EX, MAX_DELAY, perf_cycles, perf_retired, perf_lu_stalls, perf_br_flushes, perf_imem_waits, perf_dmem_waits);
                            $finish;
                        end else begin
                            $display("FAIL: tb_branch_ex trap hit (BRANCH_IN_EX=%0d MAX_DELAY=%0d code=%0d)", BRANCH_IN_EX, MAX_DELAY, dmem_wdata);
                            $fatal(1);
                        end
                    end
                    dmem[dmem_addr[9:2]] <= dmem_wdata;
                end
            end else dmem_ready <= 1'b0;
        end
    end

    initial begin
        #100000;
        $display("FAIL: tb_branch_ex timeout (pc=0x%08h)", imem_addr);
        $fatal(1);
    end
endmodule
