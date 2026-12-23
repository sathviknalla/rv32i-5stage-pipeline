`timescale 1ns / 1ps

module tb_directed_bus #(
    parameter FIX_LOAD_USE = 1,
    parameter MAX_DELAY    = 3,
    parameter BRANCH_IN_EX = 0
)();
    reg clk = 1'b0;
    reg rst = 1'b1;
    always #5 clk = ~clk;

    reg [31:0] imem [0:1023];
    reg [31:0] dmem [0:1023];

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
        .FIX_LOAD_USE(FIX_LOAD_USE),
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

    integer i;
    integer seed = 32'h12345;
    integer imem_delay = 0;
    integer dmem_delay = 0;
    integer imem_wait_cnt = 0;
    integer dmem_wait_cnt = 0;
    integer dmem_writes_to_test = 0;

    initial begin
        for (i = 0; i < 1024; i = i + 1) begin
            imem[i] = 32'h0000_0013;
            dmem[i] = 32'd0;
        end
        $readmemh("imem.mem", imem);
        if (!$value$plusargs("SEED=%d", seed)) seed = 32'h12345;
        imem_ready = 1'b0;
        dmem_ready = 1'b0;
        imem_rdata = 32'h0000_0013;
        dmem_rdata = 32'd0;
        repeat (4) @(posedge clk);
        rst = 1'b0;
    end

    // Independent random ready generation on imem and dmem
    always @(posedge clk) begin
        if (rst) begin
            imem_ready <= 1'b0;
            dmem_ready <= 1'b0;
            imem_delay <= 0;
            dmem_delay <= 0;
        end else begin
            // imem channel
            if (imem_valid && !imem_ready) begin
                if (imem_delay > 0) begin
                    imem_delay <= imem_delay - 1;
                    imem_wait_cnt <= imem_wait_cnt + 1;
                end else begin
                    imem_ready <= 1'b1;
                    imem_rdata <= imem[imem_addr[11:2]];
                end
            end else if (imem_valid && imem_ready) begin
                imem_ready <= 1'b0;
                imem_delay <= (MAX_DELAY == 0) ? 0 : ({$random(seed)} % (MAX_DELAY + 1));
            end else begin
                imem_ready <= 1'b0;
            end

            // dmem channel
            if (dmem_valid && !dmem_ready) begin
                if (dmem_delay > 0) begin
                    dmem_delay <= dmem_delay - 1;
                    dmem_wait_cnt <= dmem_wait_cnt + 1;
                end else begin
                    dmem_ready <= 1'b1;
                    if (!dmem_we) begin
                        dmem_rdata <= dmem[dmem_addr[11:2]];
                    end
                end
            end else if (dmem_valid && dmem_ready) begin
                dmem_ready <= 1'b0;
                dmem_delay <= (MAX_DELAY == 0) ? 0 : ({$random(seed)} % (MAX_DELAY + 1));
                if (dmem_we) begin
                    if (dmem_wstrb[0]) dmem[dmem_addr[11:2]][7:0]   <= dmem_wdata[7:0];
                    if (dmem_wstrb[1]) dmem[dmem_addr[11:2]][15:8]  <= dmem_wdata[15:8];
                    if (dmem_wstrb[2]) dmem[dmem_addr[11:2]][23:16] <= dmem_wdata[23:16];
                    if (dmem_wstrb[3]) dmem[dmem_addr[11:2]][31:24] <= dmem_wdata[31:24];
                    if (dmem_addr[11:2] == 10'd1023) begin
                        dmem_writes_to_test <= dmem_writes_to_test + 1;
                        if (dmem_wdata == 32'd1) begin
                            $display("PASS: Directed 58 RV32I checks on rv32i_core_bus (FIX_LOAD_USE=%0d MAX_DELAY=%0d seed=%0d) cycles=%0d retired=%0d imem_waits=%0d dmem_waits=%0d lu_stalls=%0d br_flushes=%0d",
                                     FIX_LOAD_USE, MAX_DELAY, seed, perf_cycles, perf_retired, perf_imem_waits, perf_dmem_waits, perf_lu_stalls, perf_br_flushes);
                            $finish;
                        end else begin
                            $display("FAIL: Test ID %0d failed at cycle %0d (code=%0d).", dmem_wdata >> 1, perf_cycles, dmem_wdata);
                            $fatal(1);
                        end
                    end
                end
            end else begin
                dmem_ready <= 1'b0;
            end
        end
    end

    initial begin
        #500000;
        $display("FAIL: Timeout on rv32i_core_bus directed suite (pc=0x%08h cycles=%0d).", imem_addr, perf_cycles);
        $fatal(1);
    end
endmodule
