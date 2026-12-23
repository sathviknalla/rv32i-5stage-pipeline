module requant_unit (
    input signed [31:0] acc,
    input [4:0] shift_amt,
    output reg signed [7:0] c_out
);

    reg signed [31:0] shifted;
    
    always @(*) begin
        shifted = acc >>> shift_amt;
        
        if (shifted > 127) begin
            c_out = 8'sd127;
        end else if (shifted < -128) begin
            c_out = -8'sd128; // Note: literal -128 in 8-bit signed is 8'h80
        end else begin
            c_out = shifted[7:0];
        end
    end

endmodule
