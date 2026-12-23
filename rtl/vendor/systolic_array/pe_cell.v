module pe_cell #(
    parameter GATE = 1
)(
    input clk,
    input rst,
    input load,
    input [7:0] a_in,
    input a_valid_in,
    input [7:0] b_in,
    input b_valid_in,
    output reg [7:0] a_out,
    output reg a_valid_out,
    output reg [7:0] b_out,
    output reg b_valid_out,
    output reg signed [31:0] acc,
    output skip
);

    wire a_is_zero = (a_in == 8'd0);
    wire b_is_zero = (b_in == 8'd0);
    
    // Zero-gating pulse must only fire on genuine zero data (valid=1)
    assign skip = a_valid_in && b_valid_in && (a_is_zero || b_is_zero);
    wire do_mac = a_valid_in && b_valid_in && !skip;

    // Operand isolation (controlled by parameter GATE for baseline comparison)
    wire signed [7:0] a_op = (!GATE || do_mac) ? a_in : 8'sd0;
    wire signed [7:0] b_op = (!GATE || do_mac) ? b_in : 8'sd0;
    wire signed [15:0] prod = a_op * b_op;

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            acc <= 0;
            a_out <= 0;
            a_valid_out <= 0;
            b_out <= 0;
            b_valid_out <= 0;
        end else begin
            if (load) begin
                acc <= 0;
            end else if (do_mac) begin
                acc <= acc + prod;
            end
            
            // Pass-through registered
            a_out <= a_in;
            a_valid_out <= a_valid_in;
            b_out <= b_in;
            b_valid_out <= b_valid_in;
        end
    end

endmodule
