module trajectiry_test(
    input  logic        clk,
    input  logic        rst,

    input logic [1:0] pitch_type,
    input logic [4:0] aim_x,
    input logic [4:0] aim_y,

    output logic signed [10:0] ball_x,
    output logic signed [10:0] ball_y,
    output logic [5:0] ball_r,
);
    parameter PITCH_FRAMES = 60;       // 投球飛行 0.8 秒
    
    parameter signed [10:0] PITCH_START_X = 11'sd320;
    parameter signed [10:0] PITCH_START_Y = 11'sd180;

    paremeter PITCH_4SEAM  = 2'd0;
    paremeter PITCH_CURVE  = 2'd1;
    paremeter PITCH_SPLIT  = 2'd2;
    paremeter PITCH_SINKER = 2'd3;

    
endmodule
