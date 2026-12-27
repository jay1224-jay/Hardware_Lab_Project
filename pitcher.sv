module pitcher(
    input logic clk,
    input logic rst,
    
    //debug
    output logic [15:0] LED
);  
    parameter STATE_TYPE = 3'd0;
    parameter STATE_AIM = 3'd1;
    parameter STATE_SEND = 3'd2;
    parameter STATE_WAIT = 3'd3;

    logic [2:0] state;

    parameter PITCH_4SEAM = 2'd0;
    parameter PITCH_CURVE = 2'd1;
    parameter PITCH_SPLIT = 2'd2;
    parameter PITCH_SINKER = 2'd3;

    always_ff @(posedge clk) begin
        if (rst) begin
            LED <= 0;
        end else begin
            case (state)
                STATE_TYPE: begin
                    LED[0] <= 1;

                end
                STATE_AIM: begin
                    LED[1] <= 1;

                end
                STATE_SEND: begin
                    LED[2] <= 1;

                end
                STATE_WAIT: begin
                    LED[3] <= 1;
                end
            endcase
        end
    end
endmodule