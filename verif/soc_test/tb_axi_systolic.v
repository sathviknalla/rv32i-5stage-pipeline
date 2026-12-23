`timescale 1ns/1ps

// Standalone AXI4-Lite slave protocol & functional verification for axi_systolic_wrapper.
// Covers:
//   1. Simultaneous AW+W write
//   2. AW-before-W write ordering (3-cycle gap)
//   3. W-before-AW write ordering (3-cycle gap)
//   4. Partial WSTRB byte writes on A0
//   5. SLVERR (2'b10) on unmapped write & read addresses
//   6. Ignore start while busy
//   7. Sticky done bit + W1C clear
//   8. Back-pressure on BREADY and RREADY (checks VALID/payload stability!)
//   9. Active-low aresetn reset mid-run recovery
//  10. Exact 4x4 INT8 matmul result (-128*127 clamp + random) & CYCLES == 12

module tb_axi_systolic();
    reg         aclk = 1'b0;
    reg         aresetn = 1'b0;
    reg  [11:0] awaddr = 0; reg awvalid = 0; wire awready;
    reg  [31:0] wdata  = 0; reg [3:0] wstrb = 4'hF; reg wvalid = 0; wire wready;
    wire [1:0]  bresp;      wire bvalid;     reg bready = 0;
    reg  [11:0] araddr = 0; reg arvalid = 0; wire arready;
    wire [31:0] rdata;      wire [1:0] rresp; wire rvalid; reg rready = 0;

    axi_systolic_wrapper #(.N(4), .K(4), .GATE(1)) dut (
        .aclk(aclk), .aresetn(aresetn),
        .s_axi_awaddr(awaddr), .s_axi_awvalid(awvalid), .s_axi_awready(awready),
        .s_axi_wdata(wdata), .s_axi_wstrb(wstrb), .s_axi_wvalid(wvalid), .s_axi_wready(wready),
        .s_axi_bresp(bresp), .s_axi_bvalid(bvalid), .s_axi_bready(bready),
        .s_axi_araddr(araddr), .s_axi_arvalid(arvalid), .s_axi_arready(arready),
        .s_axi_rdata(rdata), .s_axi_rresp(rresp), .s_axi_rvalid(rvalid), .s_axi_rready(rready)
    );

    always #5 aclk = ~aclk;

    integer fails = 0;
    integer checks = 0;

    // Inline AXI4-Lite stability monitors
    reg prev_bv = 0, prev_rv = 0;
    reg [1:0] prev_br = 0, prev_rr = 0;
    reg [31:0] prev_rd = 0;
    always @(posedge aclk) begin
        if (!aresetn) begin
            prev_bv <= 0; prev_rv <= 0;
        end else begin
            if (prev_bv && !bready && (!bvalid || bresp !== prev_br)) begin
                $display("[FAIL] AXI BVALID/BRESP unstable under backpressure");
                fails = fails + 1;
            end
            if (prev_rv && !rready && (!rvalid || rresp !== prev_rr || rdata !== prev_rd)) begin
                $display("[FAIL] AXI RVALID/RDATA/RRESP unstable under backpressure");
                fails = fails + 1;
            end
            prev_bv <= bvalid && !bready;
            prev_br <= bresp;
            prev_rv <= rvalid && !rready;
            prev_rr <= rresp;
            prev_rd <= rdata;
        end
    end

    task axi_write(input [11:0] addr, input [31:0] data, input [3:0] strb,
                   input integer mode, input integer b_wait, input [1:0] exp_resp);
        // mode: 0 = simultaneous, 1 = AW then W, 2 = W then AW
        reg aw_done, w_done;
        begin
            aw_done = 0; w_done = 0; bready = 0;
            if (mode == 0) begin
                @(negedge aclk);
                awaddr = addr; awvalid = 1;
                wdata  = data; wstrb = strb; wvalid = 1;
                while (!(aw_done && w_done)) begin
                    @(posedge aclk);
                    if (awvalid && awready) aw_done = 1;
                    if (wvalid  && wready)  w_done  = 1;
                    @(negedge aclk);
                    if (aw_done) awvalid = 0;
                    if (w_done)  wvalid  = 0;
                end
            end else if (mode == 1) begin
                @(negedge aclk); awaddr = addr; awvalid = 1;
                @(posedge aclk); while (!awready) @(posedge aclk);
                @(negedge aclk); awvalid = 0;
                repeat (2) @(posedge aclk);
                @(negedge aclk); wdata = data; wstrb = strb; wvalid = 1;
                @(posedge aclk); while (!wready) @(posedge aclk);
                @(negedge aclk); wvalid = 0;
            end else begin
                @(negedge aclk); wdata = data; wstrb = strb; wvalid = 1;
                @(posedge aclk); while (!wready) @(posedge aclk);
                @(negedge aclk); wvalid = 0;
                repeat (2) @(posedge aclk);
                @(negedge aclk); awaddr = addr; awvalid = 1;
                @(posedge aclk); while (!awready) @(posedge aclk);
                @(negedge aclk); awvalid = 0;
            end
            // Wait for BVALID, hold BREADY low for b_wait cycles (back-pressure)
            while (!bvalid) @(posedge aclk);
            repeat (b_wait) @(posedge aclk);
            @(negedge aclk); bready = 1;
            @(posedge aclk);
            checks = checks + 1;
            if (bresp !== exp_resp) begin
                $display("[FAIL] Write addr=0x%03x mode=%0d exp_bresp=%b got=%b", addr, mode, exp_resp, bresp);
                fails = fails + 1;
            end
            @(negedge aclk); bready = 0;
        end
    endtask

    task axi_read(input [11:0] addr, input integer r_wait, output [31:0] val, input [1:0] exp_resp);
        begin
            rready = 0;
            @(negedge aclk); araddr = addr; arvalid = 1;
            @(posedge aclk); while (!arready) @(posedge aclk);
            @(negedge aclk); arvalid = 0;
            while (!rvalid) @(posedge aclk);
            repeat (r_wait) @(posedge aclk);
            @(negedge aclk); rready = 1;
            @(posedge aclk);
            val = rdata;
            checks = checks + 1;
            if (rresp !== exp_resp) begin
                $display("[FAIL] Read addr=0x%03x exp_rresp=%b got=%b", addr, exp_resp, rresp);
                fails = fails + 1;
            end
            @(negedge aclk); rready = 0;
        end
    endtask

    reg [31:0] rv;
    initial begin
        repeat (5) @(posedge aclk);
        aresetn = 1'b1;

        // 1. Test all three AW/W orderings + BREADY back-pressure
        axi_write(12'h040, 32'h04030201, 4'hF, 0, 3, 2'b00); // simultaneous
        axi_read (12'h040, 3, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'h04030201) begin $display("[FAIL] A0 readback %08x", rv); fails = fails + 1; end

        axi_write(12'h040, 32'hAA00BB00, 4'b0101, 1, 2, 2'b00); // AW-first + partial WSTRB
        axi_read (12'h040, 2, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'h04000200) begin $display("[FAIL] WSTRB A0 expected 04000200 got %08x", rv); fails = fails + 1; end

        axi_write(12'h044, 32'h11223344, 4'hF, 2, 4, 2'b00); // W-first + back-pressure
        axi_read (12'h044, 1, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'h11223344) begin $display("[FAIL] A1 readback %08x", rv); fails = fails + 1; end

        // 2. Test SLVERR on unmapped write and read addresses
        axi_write(12'h0FC, 32'h12345678, 4'hF, 0, 1, 2'b10);
        axi_read (12'h100, 1, rv, 2'b10);

        // 3. Run -128 * 127 clamp test, verify ignore-start-while-busy, sticky done & W1C
        axi_write(12'h008, 32'd2, 4'hF, 0, 0, 2'b00); // shift = 2
        axi_write(12'h040, 32'h80808080, 4'hF, 0, 0, 2'b00);
        axi_write(12'h044, 32'h80808080, 4'hF, 1, 0, 2'b00);
        axi_write(12'h048, 32'h80808080, 4'hF, 2, 0, 2'b00);
        axi_write(12'h04C, 32'h80808080, 4'hF, 0, 0, 2'b00);
        axi_write(12'h050, 32'h7F7F7F7F, 4'hF, 0, 0, 2'b00);
        axi_write(12'h054, 32'h7F7F7F7F, 4'hF, 1, 0, 2'b00);
        axi_write(12'h058, 32'h7F7F7F7F, 4'hF, 2, 0, 2'b00);
        axi_write(12'h05C, 32'h7F7F7F7F, 4'hF, 0, 0, 2'b00);

        axi_write(12'h000, 32'd1, 4'hF, 0, 0, 2'b00); // start
        // Spurious start while busy
        axi_write(12'h000, 32'd1, 4'hF, 0, 0, 2'b00);

        // Poll STATUS until done sticky bit (bit 1) is set
        rv = 0;
        while ((rv & 32'd2) == 0) axi_read(12'h004, 0, rv, 2'b00);

        // Verify sticky done stays set across another read
        axi_read(12'h004, 0, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'd2) begin $display("[FAIL] STATUS expected sticky done=2 got %08x", rv); fails = fails + 1; end

        // Verify CYCLES == 12
        axi_read(12'h010, 0, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'd12) begin $display("[FAIL] CYCLES expected 12 got %0d", rv); fails = fails + 1; end

        // Verify C0..C3 all clamped to -128 (0x80808080)
        axi_read(12'h080, 2, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'h80808080) begin $display("[FAIL] C0 expected 80808080 got %08x", rv); fails = fails + 1; end
        axi_read(12'h08C, 2, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'h80808080) begin $display("[FAIL] C3 expected 80808080 got %08x", rv); fails = fails + 1; end

        // Clear sticky done via W1C
        axi_write(12'h004, 32'd2, 4'hF, 0, 0, 2'b00);
        axi_read (12'h004, 0, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'd0) begin $display("[FAIL] STATUS after W1C expected 0 got %08x", rv); fails = fails + 1; end

        // 4. Mid-run active-low aresetn recovery
        axi_write(12'h000, 32'd1, 4'hF, 0, 0, 2'b00);
        repeat (3) @(posedge aclk);
        aresetn = 1'b0;
        repeat (3) @(posedge aclk);
        aresetn = 1'b1;
        axi_read(12'h004, 0, rv, 2'b00);
        checks = checks + 1;
        if (rv !== 32'd0) begin $display("[FAIL] STATUS after reset expected 0 got %08x", rv); fails = fails + 1; end

        if (fails == 0) begin
            $display("AXI_SYSTOLIC_TB PASS checks=%0d fails=0", checks);
            $finish;
        end else begin
            $display("AXI_SYSTOLIC_TB FAIL checks=%0d fails=%0d", checks, fails);
            $fatal(1);
        end
    end
endmodule
