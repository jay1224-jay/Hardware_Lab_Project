module pitcher_test(
    input logic clk,
    input logic rst,
    input logic btnU,
    input logic btnD,
    input logic btnL,
    input logic btnR,

    input logic [15:0] sw,
    
    output logic [1:0] pitch_type,
    output logic [4:0] aim_x,
    output logic [4:0] aim_y,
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
            state <= STATE_TYPE;
            pitch_type <= PITCH_4SEAM;
        end else begin
            case (state)
                STATE_TYPE: begin
                    LED[0] <= 1;
                    if (btnU) begin
                        pitch_type <= PITCH_4SEAM;
                        LED[12] <= 1;
                        state <= STATE_AIM;
                        aim_x <= 16;
                        aim_y <= 16;
                    end else if (btnL) begin
                        pitch_type <= PITCH_CURVE;
                        LED[13] <= 1;
                        state <= STATE_AIM;
                        aim_x <= 16;
                        aim_y <= 16;
                    end else if (btnD) begin
                        pitch_type <= PITCH_SPLIT;
                        LED[14] <= 1;
                        state <= STATE_AIM;
                        aim_x <= 16;
                        aim_y <= 16;
                    end else if (btnR) begin
                        pitch_type <= PITCH_SINKER;
                        LED[15] <= 1;
                        state <= STATE_AIM;
                        aim_x <= 16;
                        aim_y <= 16;
                    end
                end
                STATE_AIM: begin
                    LED[1] <= 1;
                    if (btnU && aim_y > 0) begin
                        aim_y <= aim_y -1;
                    end 
                    if (btnD && aim_y < 31) begin
                        aim_y <= aim_y + 1;
                    end
                    if (btnL && aim_x > 0) begin
                        aim_x <= aim_x - 1;
                    end 
                    if (btnR && aim_x < 31) begin
                        aim_x <= aim_x + 1;
                    end
                    if (sw[0]) begin
                        state <= STATE_WAIT;
                    end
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