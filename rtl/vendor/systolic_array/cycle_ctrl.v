module cycle_ctrl #(
    parameter N = 4,
    parameter K = 4
)(
    input clk,
    input rst,
    input start,
    output reg load_en,
    output reg shift_en,
    output reg done
);

    localparam TOTAL_CYCLES = (2*N - 2) + K;
    
    localparam IDLE = 2'd0;
    localparam LOAD = 2'd1;
    localparam COMPUTE = 2'd2;
    localparam DRAIN = 2'd3;
    
    reg [1:0] state, next_state;
    reg [15:0] cycle_count;
    
    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            cycle_count <= 0;
        end else begin
            state <= next_state;
            if (state == LOAD) begin
                cycle_count <= 1; 
            end else if (state == COMPUTE) begin
                cycle_count <= cycle_count + 1;
            end
        end
    end
    
    always @(*) begin
        next_state = state;
        load_en = 0;
        shift_en = 0;
        done = 0;
        
        case (state)
            IDLE: begin
                if (start) next_state = LOAD;
            end
            LOAD: begin
                load_en = 1;
                next_state = COMPUTE;
            end
            COMPUTE: begin
                shift_en = 1;
                if (cycle_count == TOTAL_CYCLES) begin
                    next_state = DRAIN;
                end
            end
            DRAIN: begin
                done = 1;
                next_state = IDLE;
            end
            default: next_state = IDLE;
        endcase
    end

endmodule
