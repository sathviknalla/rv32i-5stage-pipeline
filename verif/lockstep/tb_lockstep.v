`timescale 1ns/1ps

module tb_lockstep();
    localparam [31:0] BASE_ADDR = 32'h8000_0000;
    localparam integer MEM_WORDS = 1 << 20; // 4 MB unified memory

    reg clk;
    reg rst;

    wire [31:0] pc_if, instr_if;
    wire [31:0] alu_result_mem, write_data_mem;
    wire MemWrite_mem, MemRead_mem;
    wire [2:0] funct3_mem;
    reg  [31:0] mem_read_data_mem;

    wire commit_valid;
    wire [31:0] commit_pc, commit_instr, commit_rd_data;
    wire [4:0]  commit_rd;
    wire [31:0] commit_mem_addr, commit_mem_wdata;
    wire [3:0]  commit_mem_wmask;

    reg [31:0] mem [0:MEM_WORDS-1];
    reg [31:0] tohost_addr;
    reg [31:0] max_cycles;
    integer cycle_cnt;
    integer retired_cnt;
    integer log_fd;
    integer i;
    reg [1023:0] hex_path;
    reg [1023:0] log_path;

    rv32i_core #(.RESET_PC(BASE_ADDR)) uut (
        .clk(clk), .rst(rst),
        .pc_if(pc_if), .instr_if(instr_if),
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

    // Combinational instruction fetch from unified 4 MB memory
    wire [19:0] if_word_idx = (pc_if - BASE_ADDR) >> 2;
    assign instr_if = ((pc_if >= BASE_ADDR) && (pc_if < BASE_ADDR + 32'h0040_0000))
                      ? mem[if_word_idx] : 32'h0000_0013;

    // Combinational data read
    wire [19:0] d_word_idx = (alu_result_mem - BASE_ADDR) >> 2;
    wire d_in_range = (alu_result_mem >= BASE_ADDR) && (alu_result_mem < BASE_ADDR + 32'h0040_0000);
    always @(*) begin
        mem_read_data_mem = 32'd0;
        if (MemRead_mem && d_in_range) begin
            case (funct3_mem)
                3'b000: begin // LB
                    case (alu_result_mem[1:0])
                        2'b00: mem_read_data_mem = {{24{mem[d_word_idx][7]}},  mem[d_word_idx][7:0]};
                        2'b01: mem_read_data_mem = {{24{mem[d_word_idx][15]}}, mem[d_word_idx][15:8]};
                        2'b10: mem_read_data_mem = {{24{mem[d_word_idx][23]}}, mem[d_word_idx][23:16]};
                        2'b11: mem_read_data_mem = {{24{mem[d_word_idx][31]}}, mem[d_word_idx][31:24]};
                    endcase
                end
                3'b001: begin // LH
                    if (alu_result_mem[1] == 1'b0)
                        mem_read_data_mem = {{16{mem[d_word_idx][15]}}, mem[d_word_idx][15:0]};
                    else
                        mem_read_data_mem = {{16{mem[d_word_idx][31]}}, mem[d_word_idx][31:16]};
                end
                3'b010: mem_read_data_mem = mem[d_word_idx]; // LW
                3'b100: begin // LBU
                    case (alu_result_mem[1:0])
                        2'b00: mem_read_data_mem = {24'd0, mem[d_word_idx][7:0]};
                        2'b01: mem_read_data_mem = {24'd0, mem[d_word_idx][15:8]};
                        2'b10: mem_read_data_mem = {24'd0, mem[d_word_idx][23:16]};
                        2'b11: mem_read_data_mem = {24'd0, mem[d_word_idx][31:24]};
                    endcase
                end
                3'b101: begin // LHU
                    if (alu_result_mem[1] == 1'b0)
                        mem_read_data_mem = {16'd0, mem[d_word_idx][15:0]};
                    else
                        mem_read_data_mem = {16'd0, mem[d_word_idx][31:16]};
                end
                default: mem_read_data_mem = 32'd0;
            endcase
        end
    end

    // Synchronous data write
    always @(posedge clk) begin
        if (!rst && MemWrite_mem && d_in_range) begin
            case (funct3_mem[1:0])
                2'b00: begin
                    case (alu_result_mem[1:0])
                        2'b00: mem[d_word_idx][7:0]   <= write_data_mem[7:0];
                        2'b01: mem[d_word_idx][15:8]  <= write_data_mem[7:0];
                        2'b10: mem[d_word_idx][23:16] <= write_data_mem[7:0];
                        2'b11: mem[d_word_idx][31:24] <= write_data_mem[7:0];
                    endcase
                end
                2'b01: begin
                    if (alu_result_mem[1] == 1'b0) mem[d_word_idx][15:0]  <= write_data_mem[15:0];
                    else                           mem[d_word_idx][31:16] <= write_data_mem[15:0];
                end
                2'b10: mem[d_word_idx] <= write_data_mem;
                default: ;
            endcase
        end
    end

    always #5 clk = ~clk;

    initial begin
        clk = 0;
        rst = 1;
        cycle_cnt = 0;
        retired_cnt = 0;
        tohost_addr = 32'h8000_0000;
        max_cycles = 32'd50000;

        for (i = 0; i < 16384; i = i + 1) mem[i] = 32'd0;

        if (!$value$plusargs("HEX=%s", hex_path)) begin
            $display("FAIL: Missing +HEX=<file>");
            $fatal(1);
        end
        if (!$value$plusargs("LOG=%s", log_path)) begin
            log_path = "rtl_commit.log";
        end
        if (!$value$plusargs("TOHOST=%h", tohost_addr)) begin
            $display("FAIL: Missing +TOHOST=<hex_addr>");
            $fatal(1);
        end
        if ($value$plusargs("MAX_CYCLES=%d", max_cycles)) begin
            // override default
        end

        $readmemh(hex_path, mem);
        log_fd = $fopen(log_path, "w");
        if (log_fd == 0) begin
            $display("FAIL: Cannot open log file %0s", log_path);
            $fatal(1);
        end

        repeat (4) @(posedge clk);
        rst = 0;
    end

    always @(posedge clk) begin
        if (!rst) begin
            cycle_cnt = cycle_cnt + 1;
            if (commit_valid) begin
                retired_cnt = retired_cnt + 1;
                $fwrite(log_fd, "%08x %08x %02d %08x %08x %08x %01x\n",
                        commit_pc, commit_instr, commit_rd, commit_rd_data,
                        commit_mem_addr, commit_mem_wdata, commit_mem_wmask);
                if ((commit_mem_wmask != 4'b0000) && (commit_mem_addr == tohost_addr)) begin
                    $fclose(log_fd);
                    if (commit_mem_wdata == 32'd1) begin
                        $display("RTL_DONE PASS cycles=%0d retired=%0d tohost=0x%08x",
                                 cycle_cnt, retired_cnt, commit_mem_wdata);
                        $finish;
                    end else begin
                        $display("RTL_DONE FAIL cycles=%0d retired=%0d tohost=0x%08x",
                                 cycle_cnt, retired_cnt, commit_mem_wdata);
                        $fatal(1);
                    end
                end
            end
            if (cycle_cnt >= max_cycles) begin
                $fclose(log_fd);
                $display("RTL_DONE TIMEOUT cycles=%0d retired=%0d pc=0x%08x",
                         cycle_cnt, retired_cnt, pc_if);
                $fatal(1);
            end
        end
    end
endmodule
