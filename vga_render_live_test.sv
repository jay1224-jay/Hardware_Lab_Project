`timescale 1ns / 1ps

`ifdef VGA_RENDER_TEST
module vga_render_live_test;
    logic pclk = 1'b0;
    logic reset = 1'b1;
    logic valid = 1'b0;
    logic [9:0] h_cnt = 10'd0;
    logic [9:0] v_cnt = 10'd0;
    logic [9:0] ball_x = 10'd320;
    logic [9:0] ball_y = 10'd265;
    logic [10:0] pitch_time_ms = 11'd0;
    logic [8:0] image_x = 9'd120;
    logic [7:0] image_y = 8'd129;
    logic scene2 = 1'b0;
    logic swing_pulse = 1'b0;
    logic bat_hollow = 1'b1;
    logic hit_pulse;
    logic miss_pulse;
    logic [3:0] vga_r, vga_g, vga_b;

    always #5 pclk = ~pclk;

    vga_render dut (
        .pclk(pclk),
        .reset(reset),
        .valid(valid),
        .h_cnt(h_cnt),
        .v_cnt(v_cnt),
        .ball_x(ball_x),
        .ball_y(ball_y),
        .pitch_time_ms(pitch_time_ms),
        .image_x(image_x),
        .image_y(image_y),
        .scene2(scene2),
        .swing_pulse(swing_pulse),
        .bat_hollow(bat_hollow),
        .hit_pulse(hit_pulse),
        .miss_pulse(miss_pulse),
        .vga_r(vga_r),
        .vga_g(vga_g),
        .vga_b(vga_b)
    );

    task automatic reset_dut;
        begin
            @(negedge pclk);
            reset = 1'b1;
            swing_pulse = 1'b0;
            valid = 1'b0;
            h_cnt = 10'd0;
            v_cnt = 10'd0;
            repeat (2) @(posedge pclk);
            @(negedge pclk);
            reset = 1'b0;
        end
    endtask

    task automatic swing_at(input logic [10:0] time_ms);
        begin
            @(negedge pclk);
            pitch_time_ms = time_ms;
            swing_pulse = 1'b1;
            @(posedge pclk);
            #1;
            swing_pulse = 1'b0;
        end
    endtask

    task automatic tick_frame_end;
        begin
            @(negedge pclk);
            valid = 1'b1;
            h_cnt = 10'd639;
            v_cnt = 10'd479;
            @(posedge pclk);
            #1;
            @(negedge pclk);
            h_cnt = 10'd0;
            v_cnt = 10'd0;
        end
    endtask

    integer frame;
    initial begin
        reset_dut();

        swing_at(11'd900);
        if (!hit_pulse || miss_pulse)
            $fatal(1, "900 ms swing should hit when the ball overlaps the bat");

        reset_dut();
        swing_at(11'd1100);
        if (!hit_pulse || miss_pulse)
            $fatal(1, "1100 ms swing should hit when the ball overlaps the bat");

        reset_dut();
        swing_at(11'd899);
        if (hit_pulse || miss_pulse)
            $fatal(1, "899 ms swing should not hit immediately");
        for (frame = 0; frame < 12; frame = frame + 1)
            tick_frame_end();
        if (!miss_pulse)
            $fatal(1, "899 ms swing should resolve as a miss/strike");

        reset_dut();
        swing_at(11'd1101);
        if (hit_pulse || miss_pulse)
            $fatal(1, "1101 ms swing should not hit immediately");
        for (frame = 0; frame < 12; frame = frame + 1)
            tick_frame_end();
        if (!miss_pulse)
            $fatal(1, "1101 ms swing should resolve as a miss/strike");

        reset_dut();
        @(negedge pclk);
        valid = 1'b1;
        pitch_time_ms = 11'd1000;
        h_cnt = ball_x;
        v_cnt = ball_y;
        @(posedge pclk);
        #1;
        if ({vga_r, vga_g, vga_b} != 12'hFFF)
            $fatal(1, "live ball coordinate should render as a white ball");

        @(negedge pclk);
        h_cnt = ball_x + 10'd8;
        @(posedge pclk);
        #1;
        if ({vga_r, vga_g, vga_b} != 12'hFFF)
            $fatal(1, "ball should grow to radius 12 pixels near the batter");

        @(negedge pclk);
        pitch_time_ms = 11'd124;
        @(posedge pclk);
        #1;
        if ({vga_r, vga_g, vga_b} == 12'hFFF)
            $fatal(1, "ball should be smaller earlier in its flight");

        @(negedge pclk);
        pitch_time_ms = 11'd0;
        h_cnt = ball_x;
        @(posedge pclk);
        #1;
        if ({vga_r, vga_g, vga_b} == 12'hFFF)
            $fatal(1, "ball should be hidden when pitch time is zero");

        $display("vga_render_live_test passed");
        $finish;
    end
endmodule

module blk_mem_bat_ui (
    input logic clka,
    input logic wea,
    input logic [18:0] addra,
    input logic [3:0] dina,
    output logic [3:0] douta
);
    always @(posedge clka)
        douta <= 4'd0;
endmodule

module blk_mem_bat (
    input logic clka,
    input logic wea,
    input logic [11:0] addra,
    input logic [11:0] dina,
    output logic [11:0] douta
);
    always @(posedge clka)
        douta <= 12'hFFF;
endmodule

module blk_mem_bat_hit (
    input logic clka,
    input logic wea,
    input logic [14:0] addra,
    input logic [11:0] dina,
    output logic [11:0] douta
);
    always @(posedge clka)
        douta <= 12'h000;
endmodule
`endif
