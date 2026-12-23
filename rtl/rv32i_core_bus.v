`timescale 1ns/1ps

// Step 2 RV32I 5-Stage Pipelined Core with:
//   - valid/ready instruction & data memory handshake (imem_*, dmem_*)
//   - Internal Load/Store Unit (byte/halfword lane shifting + sign/zero extension)
//   - Branch-redirect-during-pending-fetch handling (discards stale response)
//   - Single-issue guarantee for stalled stores
//   - Parameterized false load-use stall fix (FIX_LOAD_USE = 0 vs 1)
//   - RESET_PC parameter + WB commit trace outputs (Spike lockstep)
//   - Cycle/retired/stall/flush/mem-wait performance counters

module rv32i_core_bus #(
    parameter [31:0] RESET_PC     = 32'h8000_0000,
    parameter        FIX_LOAD_USE = 1,
    parameter        BRANCH_IN_EX = 0
)(
    input  wire        clk,
    input  wire        rst,

    // Instruction memory valid/ready interface (word-aligned read)
    output wire        imem_valid,
    input  wire        imem_ready,
    output wire [31:0] imem_addr,
    input  wire [31:0] imem_rdata,

    // Data memory valid/ready interface (word-aligned addr + byte strobes)
    output wire        dmem_valid,
    input  wire        dmem_ready,
    output wire [31:0] dmem_addr,
    output wire        dmem_we,
    output wire [3:0]  dmem_wstrb,
    output wire [31:0] dmem_wdata,
    input  wire [31:0] dmem_rdata,

    // Commit trace interface
    output wire        commit_valid,
    output wire [31:0] commit_pc,
    output wire [31:0] commit_instr,
    output wire [4:0]  commit_rd,
    output wire [31:0] commit_rd_data,
    output wire [31:0] commit_mem_addr,
    output wire [31:0] commit_mem_wdata,
    output wire [3:0]  commit_mem_wmask,

    // Performance counters
    output reg  [63:0] perf_cycles,
    output reg  [63:0] perf_retired,
    output reg  [63:0] perf_lu_stalls,
    output reg  [63:0] perf_br_flushes,
    output reg  [63:0] perf_imem_waits,
    output reg  [63:0] perf_dmem_waits
);

    // ------------------------------------------------------------------
    // Forward declarations of pipeline state
    // ------------------------------------------------------------------
    reg [31:0] pc_if;

    reg [31:0] pc_id, instr_id;
    reg        valid_id;

    reg [31:0] pc_ex, instr_ex, rs1_data_ex, rs2_data_ex, imm_ext_ex;
    reg        valid_ex;
    reg [4:0]  rs1_addr_ex, rs2_addr_ex, rd_addr_ex;
    reg [2:0]  funct3_ex, ResultSrc_ex;
    reg        RegWrite_ex, ALUSrc_ex, MemRead_ex, MemWrite_ex, Branch_ex, Jump_ex, ALUEn_ex;
    reg [3:0]  ALUCtrl_ex;

    reg [31:0] pc_mem, instr_mem, alu_result_mem, pc_target_mem, pc_plus4_mem, write_data_mem, imm_ext_mem;
    reg        valid_mem;
    reg [4:0]  rd_addr_mem;
    reg        RegWrite_mem, MemRead_mem, MemWrite_mem, Branch_mem, Jump_mem, ALUSrc_mem, cond_mem;
    reg [2:0]  ResultSrc_mem, funct3_mem;

    reg [31:0] pc_wb, instr_wb, mem_addr_wb, mem_wdata_wb;
    reg [3:0]  mem_wmask_wb;
    reg        valid_wb;
    reg [31:0] alu_result_wb, mem_read_data_wb, pc_plus4_wb, pc_target_wb, imm_ext_wb;
    reg [4:0]  rd_addr_wb;
    reg        RegWrite_wb;
    reg [2:0]  ResultSrc_wb;

    // ------------------------------------------------------------------
    // Control/hazard/bus handshake signals
    // ------------------------------------------------------------------
    wire pc_redirect_mem = valid_mem && ((Branch_mem && cond_mem) || Jump_mem);
    wire [31:0] redirect_target_mem = (Jump_mem && ALUSrc_mem)
                                    ? {alu_result_mem[31:1], 1'b0}
                                    : pc_target_mem;

    // Forward declarations for EX-stage branch resolution
    wire        pc_redirect_ex;
    wire [31:0] redirect_target_ex;

    wire        pc_redirect     = BRANCH_IN_EX ? pc_redirect_ex     : pc_redirect_mem;
    wire [31:0] redirect_target = BRANCH_IN_EX ? redirect_target_ex : redirect_target_mem;

    // Data port handshake (valid only for real MEM instructions doing load/store)
    // dmem_done ensures a stalled store/load is accepted EXACTLY ONCE even if imem stalls.
    reg        dmem_done;
    reg [31:0] dmem_rdata_q;
    reg        imem_done;
    reg [31:0] imem_rdata_q;

    wire dmem_req = valid_mem && (MemRead_mem || MemWrite_mem) && !dmem_done;
    assign dmem_valid = dmem_req;
    assign dmem_addr  = {alu_result_mem[31:2], 2'b00};
    assign dmem_we    = valid_mem && MemWrite_mem;

    // LSU: Store byte-lane shifting & strobe generation
    reg [3:0]  lsu_wstrb;
    reg [31:0] lsu_wdata;
    always @(*) begin
        lsu_wstrb = 4'b0000;
        lsu_wdata = 32'd0;
        if (valid_mem && MemWrite_mem) begin
            case (funct3_mem[1:0])
                2'b00: begin // SB
                    lsu_wstrb = 4'b0001 << alu_result_mem[1:0];
                    lsu_wdata = {4{write_data_mem[7:0]}};
                end
                2'b01: begin // SH
                    lsu_wstrb = alu_result_mem[1] ? 4'b1100 : 4'b0011;
                    lsu_wdata = {2{write_data_mem[15:0]}};
                end
                2'b10: begin // SW
                    lsu_wstrb = 4'b1111;
                    lsu_wdata = write_data_mem;
                end
                default: ;
            endcase
        end
    end
    assign dmem_wstrb = lsu_wstrb;
    assign dmem_wdata = lsu_wdata;

    // LSU: Load byte/halfword extraction & sign/zero extension
    reg [31:0] lsu_rdata;
    always @(*) begin
        lsu_rdata = 32'd0;
        if (valid_mem && MemRead_mem) begin
            case (funct3_mem)
                3'b000: begin // LB
                    case (alu_result_mem[1:0])
                        2'b00: lsu_rdata = {{24{dmem_rdata[7]}},  dmem_rdata[7:0]};
                        2'b01: lsu_rdata = {{24{dmem_rdata[15]}}, dmem_rdata[15:8]};
                        2'b10: lsu_rdata = {{24{dmem_rdata[23]}}, dmem_rdata[23:16]};
                        2'b11: lsu_rdata = {{24{dmem_rdata[31]}}, dmem_rdata[31:24]};
                    endcase
                end
                3'b001: begin // LH
                    lsu_rdata = alu_result_mem[1]
                              ? {{16{dmem_rdata[31]}}, dmem_rdata[31:16]}
                              : {{16{dmem_rdata[15]}}, dmem_rdata[15:0]};
                end
                3'b010: lsu_rdata = dmem_rdata; // LW
                3'b100: begin // LBU
                    case (alu_result_mem[1:0])
                        2'b00: lsu_rdata = {24'd0, dmem_rdata[7:0]};
                        2'b01: lsu_rdata = {24'd0, dmem_rdata[15:8]};
                        2'b10: lsu_rdata = {24'd0, dmem_rdata[23:16]};
                        2'b11: lsu_rdata = {24'd0, dmem_rdata[31:24]};
                    endcase
                end
                3'b101: begin // LHU
                    lsu_rdata = alu_result_mem[1]
                              ? {16'd0, dmem_rdata[31:16]}
                              : {16'd0, dmem_rdata[15:0]};
                end
                default: lsu_rdata = 32'd0;
            endcase
        end
    end

    // Instruction port handshake
    assign imem_valid = !rst && !imem_done;
    assign imem_addr  = pc_if;

    wire dmem_wait = dmem_valid && !dmem_ready;
    wire imem_wait = imem_valid && !imem_ready;
    wire pipe_stall = dmem_wait || imem_wait;

    // Track pending redirect target when branch resolves while imem is busy
    reg        pending_redirect;
    reg [31:0] pending_target;

    // ------------------------------------------------------------------
    // ID stage: decode & register file
    // ------------------------------------------------------------------
    wire [6:0] opcode_id = instr_id[6:0];
    wire [2:0] funct3_id = instr_id[14:12];
    wire [6:0] funct7_id = instr_id[31:25];
    wire [4:0] rs1_addr_id = instr_id[19:15];
    wire [4:0] rs2_addr_id = instr_id[24:20];
    wire [4:0] rd_addr_id  = instr_id[11:7];

    wire [31:0] rs1_data_id, rs2_data_id;
    reg  [31:0] rd_data_wb;

    reg_file RF (
        .clk(clk),
        .rs1_addr(rs1_addr_id),
        .rs2_addr(rs2_addr_id),
        .rd_addr(rd_addr_wb),
        .rd_data(rd_data_wb),
        .reg_write(valid_wb && RegWrite_wb && !pipe_stall),
        .rs1_data(rs1_data_id),
        .rs2_data(rs2_data_id)
    );

    wire RegWrite_id, ALUSrc_id, MemRead_id, MemWrite_id, Branch_id, Jump_id, ALUEn_id;
    wire [2:0] ResultSrc_id, ImmSrc_id;
    wire [3:0] ALUCtrl_id;

    control_unit CU (
        .opcode(opcode_id), .funct3(funct3_id), .funct7(funct7_id),
        .RegWrite(RegWrite_id), .ALUSrc(ALUSrc_id),
        .MemRead(MemRead_id), .MemWrite(MemWrite_id),
        .ResultSrc(ResultSrc_id), .Branch(Branch_id), .Jump(Jump_id),
        .ImmSrc(ImmSrc_id), .ALUCtrl(ALUCtrl_id), .ALUEn(ALUEn_id)
    );

    wire [31:0] imm_ext_id;
    imm_gen IG (
        .instr(instr_id), .imm_src(ImmSrc_id), .imm_ext(imm_ext_id)
    );

    // Load-use hazard detection (optional exact rs1/rs2 usage check)
    wire reads_rs1 = FIX_LOAD_USE
                   ? (opcode_id != 7'b0110111 && opcode_id != 7'b0010111 && opcode_id != 7'b1101111)
                   : 1'b1;
    wire reads_rs2 = FIX_LOAD_USE
                   ? (opcode_id == 7'b0110011 || opcode_id == 7'b0100011 || opcode_id == 7'b1100011)
                   : 1'b1;

    wire lu_stall = valid_ex && MemRead_ex && valid_id && (rd_addr_ex != 5'd0) &&
                    ((reads_rs1 && (rd_addr_ex == rs1_addr_id)) ||
                     (reads_rs2 && (rd_addr_ex == rs2_addr_id)));

    // ------------------------------------------------------------------
    // EX stage: forwarding, ALU, branch resolve
    // ------------------------------------------------------------------
    reg [31:0] forward_data_mem;
    always @(*) begin
        case (ResultSrc_mem)
            3'b000: forward_data_mem = alu_result_mem;
            3'b010: forward_data_mem = pc_plus4_mem;
            3'b011: forward_data_mem = pc_target_mem;
            3'b100: forward_data_mem = imm_ext_mem;
            default: forward_data_mem = alu_result_mem;
        endcase
    end

    wire [1:0] forward_a, forward_b;
    forward_unit FU (
        .ex_mem_rd(rd_addr_mem), .mem_wb_rd(rd_addr_wb),
        .ex_mem_regwrite(valid_mem && RegWrite_mem),
        .mem_wb_regwrite(valid_wb && RegWrite_wb),
        .id_ex_rs1(rs1_addr_ex), .id_ex_rs2(rs2_addr_ex),
        .forward_a(forward_a), .forward_b(forward_b)
    );

    wire [31:0] src_a = (forward_a == 2'b10) ? forward_data_mem :
                        (forward_a == 2'b01) ? rd_data_wb : rs1_data_ex;
    wire [31:0] forwarded_rs2 = (forward_b == 2'b10) ? forward_data_mem :
                                (forward_b == 2'b01) ? rd_data_wb : rs2_data_ex;
    wire [31:0] src_b = ALUSrc_ex ? imm_ext_ex : forwarded_rs2;

    wire [31:0] alu_in_a = ALUEn_ex ? src_a : 32'd0;
    wire [31:0] alu_in_b = ALUEn_ex ? src_b : 32'd0;
    wire [31:0] alu_result_ex;
    alu ALU (.a(alu_in_a), .b(alu_in_b), .alu_ctrl(ALUCtrl_ex), .result(alu_result_ex));

    wire [31:0] pc_target_ex = pc_ex + imm_ext_ex;
    wire cond_ex;
    branch_resolve BR (.branch_type(funct3_ex), .a(src_a), .b(src_b), .cond(cond_ex));

    assign pc_redirect_ex     = valid_ex && ((Branch_ex && cond_ex) || Jump_ex);
    assign redirect_target_ex = (Jump_ex && ALUSrc_ex)
                              ? {alu_result_ex[31:1], 1'b0}
                              : pc_target_ex;

    // WB mux
    always @(*) begin
        case (ResultSrc_wb)
            3'b000: rd_data_wb = alu_result_wb;
            3'b001: rd_data_wb = mem_read_data_wb;
            3'b010: rd_data_wb = pc_plus4_wb;
            3'b011: rd_data_wb = pc_target_wb;
            3'b100: rd_data_wb = imm_ext_wb;
            default: rd_data_wb = 32'd0;
        endcase
    end

    // Commit trace outputs
    assign commit_valid     = valid_wb && !pipe_stall;
    assign commit_pc        = pc_wb;
    assign commit_instr     = instr_wb;
    assign commit_rd        = (RegWrite_wb && rd_addr_wb != 5'd0) ? rd_addr_wb : 5'd0;
    assign commit_rd_data   = (RegWrite_wb && rd_addr_wb != 5'd0) ? rd_data_wb : 32'd0;
    assign commit_mem_addr  = mem_addr_wb;
    assign commit_mem_wdata = mem_wdata_wb;
    assign commit_mem_wmask = mem_wmask_wb;

    // ------------------------------------------------------------------
    // Sequential pipeline update
    // ------------------------------------------------------------------
    always @(posedge clk) begin
        if (rst) begin
            pc_if            <= RESET_PC;
            pending_redirect <= 1'b0;
            pending_target   <= 32'd0;
            dmem_done        <= 1'b0;
            dmem_rdata_q     <= 32'd0;
            imem_done        <= 1'b0;
            imem_rdata_q     <= 32'h0000_0013;

            pc_id <= 0; instr_id <= 32'h0000_0013; valid_id <= 1'b0;

            pc_ex <= 0; instr_ex <= 32'h0000_0013; valid_ex <= 1'b0;
            rs1_data_ex <= 0; rs2_data_ex <= 0; imm_ext_ex <= 0;
            rs1_addr_ex <= 0; rs2_addr_ex <= 0; rd_addr_ex <= 0; funct3_ex <= 0;
            RegWrite_ex <= 0; ALUSrc_ex <= 0; MemRead_ex <= 0; MemWrite_ex <= 0;
            ResultSrc_ex <= 0; Branch_ex <= 0; Jump_ex <= 0; ALUCtrl_ex <= 0; ALUEn_ex <= 0;

            pc_mem <= 0; instr_mem <= 32'h0000_0013; valid_mem <= 1'b0;
            alu_result_mem <= 0; pc_target_mem <= 0; pc_plus4_mem <= 0;
            write_data_mem <= 0; imm_ext_mem <= 0; rd_addr_mem <= 0;
            RegWrite_mem <= 0; MemRead_mem <= 0; MemWrite_mem <= 0;
            ResultSrc_mem <= 0; funct3_mem <= 0;
            Branch_mem <= 0; Jump_mem <= 0; ALUSrc_mem <= 0; cond_mem <= 0;

            pc_wb <= 0; instr_wb <= 32'h0000_0013; valid_wb <= 1'b0;
            mem_addr_wb <= 0; mem_wdata_wb <= 0; mem_wmask_wb <= 4'b0000;
            alu_result_wb <= 0; mem_read_data_wb <= 0; pc_plus4_wb <= 0;
            pc_target_wb <= 0; imm_ext_wb <= 0; rd_addr_wb <= 0;
            RegWrite_wb <= 0; ResultSrc_wb <= 0;

            perf_cycles <= 0; perf_retired <= 0; perf_lu_stalls <= 0;
            perf_br_flushes <= 0; perf_imem_waits <= 0; perf_dmem_waits <= 0;
        end else begin
            perf_cycles <= perf_cycles + 64'd1;
            if (dmem_wait) perf_dmem_waits <= perf_dmem_waits + 64'd1;
            if (imem_wait) perf_imem_waits <= perf_imem_waits + 64'd1;

            if (pipe_stall) begin
                // Capture whichever port handshaked early so it is NEVER issued twice!
                if (dmem_valid && dmem_ready) begin
                    dmem_done    <= 1'b1;
                    dmem_rdata_q <= lsu_rdata;
                end
                if (imem_valid && imem_ready) begin
                    imem_done    <= 1'b1;
                    imem_rdata_q <= imem_rdata;
                end
                // If a branch redirect is asserted while a fetch is still pending,
                // latch it so the returning stale instruction is discarded cleanly.
                if (pc_redirect && !pending_redirect) begin
                    pending_redirect <= 1'b1;
                    pending_target   <= redirect_target;
                end
            end else begin
                // Advance pipeline (both ports ready or already completed)
                dmem_done <= 1'b0;
                imem_done <= 1'b0;
                if (commit_valid) perf_retired <= perf_retired + 64'd1;

                if (pc_redirect || pending_redirect) begin
                    perf_br_flushes <= perf_br_flushes + 64'd1;
                    pc_if            <= pending_redirect ? pending_target : redirect_target;
                    pending_redirect <= 1'b0;
                    // Flush IF/ID and ID/EX (2 stages for BRANCH_IN_EX=1)
                    pc_id <= 0; instr_id <= 32'h0000_0013; valid_id <= 1'b0;
                    pc_ex <= 0; instr_ex <= 32'h0000_0013; valid_ex <= 1'b0;
                    RegWrite_ex <= 0; MemRead_ex <= 0; MemWrite_ex <= 0; Branch_ex <= 0; Jump_ex <= 0;
                    if (BRANCH_IN_EX) begin
                        // Branch/JAL/JALR in EX advances into MEM so JAL/JALR writes rd and retires
                        pc_mem <= pc_ex; instr_mem <= instr_ex; valid_mem <= valid_ex;
                        alu_result_mem <= alu_result_ex; pc_target_mem <= pc_target_ex; pc_plus4_mem <= pc_ex + 32'd4;
                        write_data_mem <= forwarded_rs2; imm_ext_mem <= imm_ext_ex; rd_addr_mem <= rd_addr_ex;
                        RegWrite_mem <= RegWrite_ex; MemRead_mem <= MemRead_ex; MemWrite_mem <= MemWrite_ex;
                        ResultSrc_mem <= ResultSrc_ex; funct3_mem <= funct3_ex;
                        Branch_mem <= Branch_ex; Jump_mem <= Jump_ex; ALUSrc_mem <= ALUSrc_ex; cond_mem <= cond_ex;
                    end else begin
                        // BRANCH_IN_EX=0: also flush EX/MEM (3 stages)
                        pc_mem <= 0; instr_mem <= 32'h0000_0013; valid_mem <= 1'b0;
                        RegWrite_mem <= 0; MemRead_mem <= 0; MemWrite_mem <= 0; Branch_mem <= 0; Jump_mem <= 0;
                    end
                end else if (lu_stall) begin
                    perf_lu_stalls <= perf_lu_stalls + 64'd1;
                    // Hold PC & IF/ID; inject bubble into ID/EX
                    pc_ex <= 0; instr_ex <= 32'h0000_0013; valid_ex <= 1'b0;
                    RegWrite_ex <= 0; MemRead_ex <= 0; MemWrite_ex <= 0; Branch_ex <= 0; Jump_ex <= 0;
                    // Advance EX -> MEM
                    pc_mem <= pc_ex; instr_mem <= instr_ex; valid_mem <= valid_ex;
                    alu_result_mem <= alu_result_ex; pc_target_mem <= pc_target_ex; pc_plus4_mem <= pc_ex + 32'd4;
                    write_data_mem <= forwarded_rs2; imm_ext_mem <= imm_ext_ex; rd_addr_mem <= rd_addr_ex;
                    RegWrite_mem <= RegWrite_ex; MemRead_mem <= MemRead_ex; MemWrite_mem <= MemWrite_ex;
                    ResultSrc_mem <= ResultSrc_ex; funct3_mem <= funct3_ex;
                    Branch_mem <= Branch_ex; Jump_mem <= Jump_ex; ALUSrc_mem <= ALUSrc_ex; cond_mem <= cond_ex;
                end else begin
                    // Normal advance
                    pc_if <= pc_if + 32'd4;
                    pc_id <= pc_if;
                    instr_id <= imem_done ? imem_rdata_q : imem_rdata;
                    valid_id <= 1'b1;

                    pc_ex <= pc_id; instr_ex <= instr_id; valid_ex <= valid_id;
                    rs1_data_ex <= rs1_data_id; rs2_data_ex <= rs2_data_id; imm_ext_ex <= imm_ext_id;
                    rs1_addr_ex <= rs1_addr_id; rs2_addr_ex <= rs2_addr_id; rd_addr_ex <= rd_addr_id;
                    funct3_ex <= funct3_id;
                    RegWrite_ex <= RegWrite_id; ALUSrc_ex <= ALUSrc_id;
                    MemRead_ex <= MemRead_id; MemWrite_ex <= MemWrite_id;
                    ResultSrc_ex <= ResultSrc_id; Branch_ex <= Branch_id; Jump_ex <= Jump_id;
                    ALUCtrl_ex <= ALUCtrl_id; ALUEn_ex <= ALUEn_id;

                    pc_mem <= pc_ex; instr_mem <= instr_ex; valid_mem <= valid_ex;
                    alu_result_mem <= alu_result_ex; pc_target_mem <= pc_target_ex; pc_plus4_mem <= pc_ex + 32'd4;
                    write_data_mem <= forwarded_rs2; imm_ext_mem <= imm_ext_ex; rd_addr_mem <= rd_addr_ex;
                    RegWrite_mem <= RegWrite_ex; MemRead_mem <= MemRead_ex; MemWrite_mem <= MemWrite_ex;
                    ResultSrc_mem <= ResultSrc_ex; funct3_mem <= funct3_ex;
                    Branch_mem <= Branch_ex; Jump_mem <= Jump_ex; ALUSrc_mem <= ALUSrc_ex; cond_mem <= cond_ex;
                end

                // MEM -> WB always advances when !pipe_stall
                pc_wb <= pc_mem; instr_wb <= instr_mem; valid_wb <= valid_mem;
                mem_addr_wb <= alu_result_mem; mem_wdata_wb <= write_data_mem; mem_wmask_wb <= lsu_wstrb;
                alu_result_wb <= alu_result_mem;
                mem_read_data_wb <= dmem_done ? dmem_rdata_q : lsu_rdata;
                pc_plus4_wb <= pc_plus4_mem; pc_target_wb <= pc_target_mem; imm_ext_wb <= imm_ext_mem;
                rd_addr_wb <= rd_addr_mem; RegWrite_wb <= RegWrite_mem; ResultSrc_wb <= ResultSrc_mem;
            end
        end
    end

endmodule
