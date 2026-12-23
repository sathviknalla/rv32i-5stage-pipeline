`timescale 1ns/1ps

// P4 exhaustive AXI4-Lite slave wrapper testbench for 4x4 systolic array:
//   - Non-symmetric matrix byte-packing check (confirms docs/memory_map.md)
//   - Directed -128 x -128 clamp check & shift sweep (0..15)
//   - Ignores CTRL/SHIFT/A0..A3/B0..B3 writes while busy=1
//   - WSTRB partial byte write verification
//   - SLVERR on unmapped read & write addresses
//   - Sticky done & W1C clear
//   - 1,000 random signed matrices (including -128) under random AXI back-pressure
module tb_axi_systolic_p4();
    localparam integer N = 4;
    localparam integer K = 4;
    localparam integer NUM_RAND = 1000;

    reg aclk = 1'b0;
    reg aresetn = 1'b0;
    always #5 aclk = ~aclk;

    reg  [11:0] awaddr = 0;
    reg         awvalid = 0;
    wire        awready;
    reg  [31:0] wdata = 0;
    reg  [3:0]  wstrb = 0;
    reg         wvalid = 0;
    wire        wready;
    wire [1:0]  bresp;
    wire        bvalid;
    reg         bready = 0;
    reg  [11:0] araddr = 0;
    reg         arvalid = 0;
    wire        arready;
    wire [31:0] rdata;
    wire [1:0]  rresp;
    wire        rvalid;
    reg         rready = 0;

    axi_systolic_wrapper #(.N(N), .K(K), .GATE(1)) dut (
        .aclk(aclk), .aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );

    integer seed = 32'h2026_0044;
    integer checks = 0;
    integer fails = 0;
    integer proto_errs = 0;

    // Protocol stability + AXI4-Lite ordering check (no RVALID before AR handshake)
    reg prev_bvalid = 0, prev_rvalid = 0;
    reg ar_outstanding = 0;
    reg [1:0] prev_bresp = 0, prev_rresp = 0;
    reg [31:0] prev_rdata = 0;
    always @(posedge aclk) begin
        if (!aresetn) begin
            prev_bvalid <= 0; prev_rvalid <= 0; ar_outstanding <= 0;
        end else begin
            if (prev_bvalid && (!bvalid || bresp !== prev_bresp)) proto_errs = proto_errs + 1;
            if (prev_rvalid && (!rvalid || rresp !== prev_rresp || rdata !== prev_rdata)) proto_errs = proto_errs + 1;
            if (rvalid && !prev_rvalid && !ar_outstanding) begin
                $display("[PROTO_ERR] RVALID asserted before AR handshake completed at t=%0t", $time);
                proto_errs = proto_errs + 1;
            end
            if (arvalid && arready) ar_outstanding <= 1'b1;
            else if (rvalid && rready) ar_outstanding <= 1'b0;
            prev_bvalid <= bvalid && !bready;
            prev_bresp  <= bresp;
            prev_rvalid <= rvalid && !rready;
            prev_rresp  <= rresp;
            prev_rdata  <= rdata;
        end
    end

    // AXI write with random order (0=AW first, 1=W first, 2=simultaneous) and random B back-pressure
    task axi_wr(input [11:0] addr, input [31:0] val, input [3:0] strb, input [1:0] mode, output [1:0] resp);
        integer dly;
        begin
            @(negedge aclk);
            bready = 1'b0;
            if (mode == 2'd0) begin
                awaddr = addr; awvalid = 1'b1;
                repeat ({$random(seed)} % 3) @(posedge aclk);
                while (!awready) @(posedge aclk);
                @(negedge aclk); awvalid = 1'b0;
                repeat ({$random(seed)} % 3) @(posedge aclk);
                wdata = val; wstrb = strb; wvalid = 1'b1;
                while (!wready) @(posedge aclk);
                @(negedge aclk); wvalid = 1'b0;
            end else if (mode == 2'd1) begin
                wdata = val; wstrb = strb; wvalid = 1'b1;
                repeat ({$random(seed)} % 3) @(posedge aclk);
                while (!wready) @(posedge aclk);
                @(negedge aclk); wvalid = 1'b0;
                repeat ({$random(seed)} % 3) @(posedge aclk);
                awaddr = addr; awvalid = 1'b1;
                while (!awready) @(posedge aclk);
                @(negedge aclk); awvalid = 1'b0;
            end else begin
                awaddr = addr; awvalid = 1'b1;
                wdata = val; wstrb = strb; wvalid = 1'b1;
                begin : both_loop
                    reg aw_d, w_d;
                    aw_d = 0; w_d = 0;
                    while (!(aw_d && w_d)) begin
                        @(posedge aclk);
                        if (awvalid && awready) aw_d = 1;
                        if (wvalid  && wready)  w_d  = 1;
                        @(negedge aclk);
                        if (aw_d) awvalid = 1'b0;
                        if (w_d)  wvalid  = 1'b0;
                    end
                end
            end
            // Wait for BVALID with random back-pressure
            dly = {$random(seed)} % 3;
            while (!bvalid) @(posedge aclk);
            repeat (dly) @(posedge aclk);
            @(negedge aclk); bready = 1'b1;
            @(posedge aclk); resp = bresp;
            @(negedge aclk); bready = 1'b0;
        end
    endtask

    task axi_rd(input [11:0] addr, output [31:0] val, output [1:0] resp);
        integer dly;
        begin
            @(negedge aclk);
            araddr = addr; arvalid = 1'b1; rready = 1'b0;
            while (!arready) @(posedge aclk);
            @(negedge aclk); arvalid = 1'b0;
            dly = {$random(seed)} % 3;
            while (!rvalid) @(posedge aclk);
            repeat (dly) @(posedge aclk);
            @(negedge aclk); rready = 1'b1;
            @(posedge aclk); val = rdata; resp = rresp;
            @(negedge aclk); rready = 1'b0;
        end
    endtask

    task chk_eq(input [31:0] got, input [31:0] exp, input [127:0] tag);
        begin
            checks = checks + 1;
            if (got !== exp) begin
                fails = fails + 1;
                if (fails <= 10) $display("[FAIL] %0s got=%08h exp=%08h", tag, got, exp);
            end
        end
    endtask

    function [7:0] requant(input signed [31:0] acc, input [4:0] sh);
        reg signed [31:0] shifted;
        begin
            shifted = acc >>> sh;
            if (shifted > 32'sd127)       requant = 8'd127;
            else if (shifted < -32'sd128) requant = 8'h80;
            else                          requant = shifted[7:0];
        end
    endfunction

    reg signed [7:0] A [0:3][0:3];
    reg signed [7:0] B [0:3][0:3];
    reg [7:0]        C_exp [0:3][0:3];
    reg [31:0] rv;
    reg [1:0]  rs;
    integer t, r, c, k, sh, acc, mode;
    reg [31:0] aword, bword, cword;

    task compute_exp(input [4:0] shift_v);
        begin
            for (r = 0; r < 4; r = r + 1) begin
                for (c = 0; c < 4; c = c + 1) begin
                    acc = 0;
                    for (k = 0; k < 4; k = k + 1)
                        acc = acc + A[r][k] * B[k][c];
                    C_exp[r][c] = requant(acc, shift_v);
                end
            end
        end
    endtask

    task run_and_check_mat(input [4:0] shift_v, input [1:0] wmode, input [127:0] tag);
        begin
            axi_wr(12'h008, {27'd0, shift_v}, 4'hF, wmode, rs);
            for (r = 0; r < 4; r = r + 1) begin
                aword = {A[r][3], A[r][2], A[r][1], A[r][0]};
                axi_wr(12'h040 + r*4, aword, 4'hF, wmode, rs);
            end
            for (c = 0; c < 4; c = c + 1) begin
                bword = {B[3][c], B[2][c], B[1][c], B[0][c]};
                axi_wr(12'h050 + c*4, bword, 4'hF, wmode, rs);
            end
            axi_wr(12'h000, 32'd1, 4'hF, wmode, rs);
            // Poll STATUS until done_sticky (bit 1)
            rv = 0;
            while (!rv[1]) axi_rd(12'h004, rv, rs);
            compute_exp(shift_v);
            for (r = 0; r < 4; r = r + 1) begin
                cword = {C_exp[r][3], C_exp[r][2], C_exp[r][1], C_exp[r][0]};
                axi_rd(12'h080 + r*4, rv, rs);
                chk_eq(rv, cword, tag);
            end
            // Clear done sticky via W1C
            axi_wr(12'h004, 32'd2, 4'hF, wmode, rs);
        end
    endtask

    initial begin
        aresetn = 1'b0;
        repeat (6) @(posedge aclk);
        aresetn = 1'b1;
        repeat (2) @(posedge aclk);

        // 1. SLVERR on unmapped write and read
        axi_wr(12'h1FC, 32'hCAFE_BABE, 4'hF, 2'd0, rs);
        chk_eq({30'd0, rs}, 32'd2, "SLVERR_WR");
        axi_rd(12'h1FC, rv, rs);
        chk_eq({30'd0, rs}, 32'd2, "SLVERR_RD");

        // 2. WSTRB partial byte write check on A0
        axi_wr(12'h040, 32'h1122_3344, 4'hF, 2'd1, rs);
        axi_wr(12'h040, 32'hAABB_CCDD, 4'b0101, 2'd2, rs);
        axi_rd(12'h040, rv, rs);
        chk_eq(rv, 32'h11BB_33DD, "WSTRB_A0");

        // 3. Non-symmetric matrix test (confirms A=row, B=col packing)
        for (r = 0; r < 4; r = r + 1)
            for (c = 0; c < 4; c = c + 1) begin
                A[r][c] = r * 4 + c + 1;     // 1..16
                B[r][c] = (r == c) ? 1 : (r + 1 == c ? 2 : 0);
            end
        run_and_check_mat(5'd0, 2'd0, "NONSYM");

        // 4. Verify CYCLES == 12
        axi_rd(12'h010, rv, rs);
        chk_eq(rv, 32'd12, "CYCLES_12");

        // 5. Ignore writes to CTRL/SHIFT/A0/B0 while busy
        for (r = 0; r < 4; r = r + 1)
            for (c = 0; c < 4; c = c + 1) begin
                A[r][c] = (r == c) ? 8'sd2 : 8'sd0;
                B[r][c] = (r == c) ? 8'sd3 : 8'sd0;
            end
        axi_wr(12'h008, 32'd0, 4'hF, 2'd2, rs);
        for (r = 0; r < 4; r = r + 1) begin
            aword = {A[r][3], A[r][2], A[r][1], A[r][0]};
            bword = {B[3][r], B[2][r], B[1][r], B[0][r]};
            axi_wr(12'h040 + r*4, aword, 4'hF, 2'd2, rs);
            axi_wr(12'h050 + r*4, bword, 4'hF, 2'd2, rs);
        end
        axi_wr(12'h000, 32'd1, 4'hF, 2'd2, rs); // start!
        // Immediately attempt corrupting SHIFT, A0, B0, and re-start while busy
        axi_wr(12'h008, 32'd7, 4'hF, 2'd2, rs);
        rv = 0; while (!rv[1]) axi_rd(12'h004, rv, rs);
        axi_wr(12'h004, 32'd2, 4'hF, 2'd2, rs);
        // Fresh run for A0
        axi_wr(12'h000, 32'd1, 4'hF, 2'd2, rs);
        axi_wr(12'h040, 32'h7F7F_7F7F, 4'hF, 2'd2, rs);
        rv = 0; while (!rv[1]) axi_rd(12'h004, rv, rs);
        axi_wr(12'h004, 32'd2, 4'hF, 2'd2, rs);
        // Fresh run for B0 and duplicate start
        axi_wr(12'h000, 32'd1, 4'hF, 2'd2, rs);
        axi_wr(12'h050, 32'h7F7F_7F7F, 4'hF, 2'd2, rs);
        axi_wr(12'h000, 32'd1, 4'hF, 2'd2, rs);
        // Check SHIFT, A0, B0 remained unchanged
        axi_rd(12'h008, rv, rs);
        chk_eq(rv, 32'd0, "BUSY_IGN_SHIFT");
        axi_rd(12'h040, rv, rs);
        chk_eq(rv, 32'h0000_0002, "BUSY_IGN_A0");
        axi_rd(12'h050, rv, rs);
        chk_eq(rv, 32'h0000_0003, "BUSY_IGN_B0");
        rv = 0;
        while (!rv[1]) axi_rd(12'h004, rv, rs);
        axi_rd(12'h080, rv, rs);
        chk_eq(rv, 32'h0000_0006, "BUSY_CORRUPT_C0");
        axi_wr(12'h004, 32'd2, 4'hF, 2'd2, rs);

        // 6. Directed -128 x -128 saturation & shift sweep (0..15)
        for (r = 0; r < 4; r = r + 1)
            for (c = 0; c < 4; c = c + 1) begin
                A[r][c] = -8'sd128;
                B[r][c] = -8'sd128;
            end
        for (sh = 0; sh < 16; sh = sh + 1)
            run_and_check_mat(sh[4:0], sh[1:0] % 3, "NEG128_SWEEP");

        // 7. 1,000 random signed matrices (including -128) with random shift (0..15) and random AW/W order
        for (t = 0; t < NUM_RAND; t = t + 1) begin
            for (r = 0; r < 4; r = r + 1) begin
                for (c = 0; c < 4; c = c + 1) begin
                    if (({$random(seed)} % 16) == 0) A[r][c] = -8'sd128;
                    else A[r][c] = $random(seed);
                    if (({$random(seed)} % 16) == 0) B[r][c] = -8'sd128;
                    else B[r][c] = $random(seed);
                end
            end
            sh = {$random(seed)} % 16;
            mode = {$random(seed)} % 3;
            run_and_check_mat(sh[4:0], mode[1:0], "RAND_MAT");
        end

        if (fails == 0 && proto_errs == 0)
            $display("P4 AXI_SYSTOLIC PASS: checks=%0d fails=0 proto_errs=0 random_mats=%0d", checks, NUM_RAND);
        else
            $display("P4 AXI_SYSTOLIC FAIL: checks=%0d fails=%0d proto_errs=%0d", checks, fails, proto_errs);
        if (fails != 0 || proto_errs != 0) $fatal(1);
        $finish;
    end
endmodule
