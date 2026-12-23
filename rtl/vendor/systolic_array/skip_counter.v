module skip_counter #(
    parameter N = 4
)(
    input clk,
    input rst,
    input start,
    input [N*N-1:0] skip_pulses,
    output reg [15:0] skip_count
);

    integer i;
    reg [$clog2(N*N+1)-1:0] current_skips;
    
    always @(*) begin
        current_skips = 0;
        for (i = 0; i < N*N; i = i + 1) begin
            current_skips = current_skips + skip_pulses[i];
        end
    end
    
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            skip_count <= 16'd0;
        end else if (start) begin
            skip_count <= 16'd0;
        end else begin
            skip_count <= skip_count + current_skips;
        end
    end

endmodule
