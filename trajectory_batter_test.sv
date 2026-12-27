`ifdef TRAJECTORY_BATTER_TEST
`timescale 1ns/1ps

module trajectory_batter_test;
    logic clk = 1'b0;
    logic rst = 1'b1;
    logic frame_tick = 1'b0;
    logic pitch_start = 1'b0;
    logic pitch_reset = 1'b0;
    logic [1:0] pitch_type = 2'd0;
    logic signed [10:0] ball_x, ball_y;
    logic [4:0] ball_r;
    logic pitch_active, pitch_done;

    always #5 clk = ~clk;

    trajectory_batter #(
        .PITCH_DELAY_FRAMES(0),
        .PITCH_TRAVEL_FRAMES(60)
    ) dut (
        .clk(clk),
        .rst(rst),
        .frame_tick(frame_tick),
        .pitch_start(pitch_start),
        .pitch_reset(pitch_reset),
        .pitch_type(pitch_type),
        .aim_x(5'd16),
        .aim_y(5'd16),
        .ball_x(ball_x),
        .ball_y(ball_y),
        .ball_r(ball_r),
        .pitch_active(pitch_active),
        .pitch_done(pitch_done)
    );

    task automatic reset_dut;
        begin
            @(negedge clk);
            rst = 1'b1;
            pitch_start = 1'b0;
            frame_tick = 1'b0;
            repeat (2) @(posedge clk);
            @(negedge clk);
            rst = 1'b0;
        end
    endtask

    task automatic tick_frame;
        begin
            @(negedge clk);
            frame_tick = 1'b1;
            @(posedge clk);
            #1 frame_tick = 1'b0;
        end
    endtask

    task automatic check_pitch(
        input logic [1:0] pitch_kind,
        input logic signed [10:0] expected_mid_x,
        input logic signed [10:0] expected_mid_y
    );
        integer i;
        begin
            reset_dut();
            pitch_type = pitch_kind;
            @(negedge clk);
            pitch_start = 1'b1;
            @(posedge clk);
            #1 pitch_start = 1'b0;
            if (!pitch_active)
                $fatal(1, "pitch type %0d did not start", pitch_kind);

            for (i = 0; i < 41; i = i + 1)
                tick_frame();

            if (ball_x !== expected_mid_x || ball_y !== expected_mid_y)
                $fatal(1, "pitch type %0d midpoint was (%0d,%0d), expected (%0d,%0d)",
                       pitch_kind, ball_x, ball_y, expected_mid_x, expected_mid_y);

            for (i = 0; i < 20; i = i + 1)
                tick_frame();

            if (pitch_active || !pitch_done || ball_x !== 11'sd320 || ball_y !== 11'sd275)
                $fatal(1, "pitch type %0d did not finish at the target", pitch_kind);
        end
    endtask

    initial begin
        check_pitch(2'd0, 11'sd313, 11'sd250);
        check_pitch(2'd1, 11'sd282, 11'sd219);
        check_pitch(2'd2, 11'sd313, 11'sd188);
        check_pitch(2'd3, 11'sd344, 11'sd219);
        $display("trajectory_batter_test passed");
        $finish;
    end
endmodule
`endif
