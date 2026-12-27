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

endmodule