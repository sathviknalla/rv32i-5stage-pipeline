module shiftbuf #(
    parameter K = 4,
    parameter SKEW = 0
)(
    input clk,
    input rst,
    input load_en,
    input shift_en,
    input [(K*8)-1:0] data_in,
    output wire [7:0] d_out,
    output wire valid_out
);

    localparam DEPTH = K + SKEW;
    reg [7:0] data_buf [0:DEPTH-1];
    reg valid_buf [0:DEPTH-1];
    
    assign d_out = data_buf[0];
    assign valid_out = valid_buf[0];
    
    integer i;
    
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            for (i = 0; i < DEPTH; i = i + 1) begin
                data_buf[i] <= 8'd0;
                valid_buf[i] <= 1'b0;
            end
        end else if (load_en) begin
            // Load skewed data
            for (i = 0; i < SKEW; i = i + 1) begin
                data_buf[i] <= 8'd0;
                valid_buf[i] <= 1'b0;
            end
            for (i = 0; i < K; i = i + 1) begin
                data_buf[i + SKEW] <= data_in[i*8 +: 8];
                valid_buf[i + SKEW] <= 1'b1;
            end
        end else if (shift_en) begin
            for (i = 0; i < DEPTH-1; i = i + 1) begin
                data_buf[i] <= data_buf[i+1];
                valid_buf[i] <= valid_buf[i+1];
            end
            
            // Push invalid zeroes at the end
            data_buf[DEPTH-1] <= 8'd0;
            valid_buf[DEPTH-1] <= 1'b0;
        end
    end
endmodule
