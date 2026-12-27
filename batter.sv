module batter #(
    parameter logic TEST_BALL_ANIMATION = 1'b1
) (
    input  logic       clk,
    input  logic       rst,
    input  logic       JSTK_MISO,
    input  logic       btnL,
    input  logic       btnR,
    input  logic [9:0] ball_x,
    input  logic [9:0] ball_y,
    input  logic [10:0] pitch_time_ms,
    output logic       JSTK_MOSI,
    output logic       JSTK_SCLK,
    output logic       JSTK_CS,
    output logic       hsync,
    output logic       vsync,
    output logic [3:0] vgaRed,
    output logic [3:0] vgaGreen,
    output logic [3:0] vgaBlue,
    output logic [3:0] LED
);

    logic pclk;
    logic [9:0] h_cnt;
    logic [9:0] v_cnt;
    logic       valid;
    logic [8:0] image_x;
    logic [7:0] image_y;
    logic [8:0] image_x_meta;
    logic [7:0] image_y_meta;
    logic [8:0] image_x_sync;
    logic [7:0] image_y_sync;
    logic [9:0] ball_x_meta;
    logic [9:0] ball_y_meta;
    logic [10:0] pitch_time_meta;
    logic [9:0] ball_x_sync;
    logic [9:0] ball_y_sync;
    logic [10:0] pitch_time_sync;
    logic [9:0] source_ball_x;
    logic [9:0] source_ball_y;
    logic [10:0] source_pitch_time_ms;
    logic test_frame_end;
    logic [8:0] frame_x;
    logic [7:0] frame_y;
    logic [9:0] frame_ball_x;
    logic [9:0] frame_ball_y;
    logic [10:0] frame_pitch_time_ms;
    logic       vsync_d;
    logic       bat_hollow = 1'b1;
    logic       frame_bat_hollow = 1'b1;
    logic       frame_scene2 = 1'b0;
    logic       scene2_active = 1'b0;
    logic       renderer_hit;
    logic       renderer_miss;
    logic       btnL_meta;
    logic       btnL_sync;
    logic       btnL_debounced;
    logic [19:0] btnL_count;
    logic       btnR_meta;
    logic       btnR_sync;
    logic       btnR_debounced;
    logic [19:0] btnR_count;
    logic       btnR_pixel_meta;
    logic       btnR_pixel_sync;
    logic       btnR_pixel_d;
    logic       btnL_pixel_meta;
    logic       btnL_pixel_sync;
    logic       btnL_pixel_d;
    logic       btnL_deb_one;
    logic       btn_deb_one;

    localparam integer BTN_DEBOUNCE_CYCLES = 1000000;
    localparam integer TEST_FLIGHT_FRAMES = 60;
    localparam integer TEST_HOLD_END_FRAME = 72;
    localparam integer TEST_CYCLE_FRAMES = 90;
    localparam integer TEST_INTERMISSION_FRAMES = 180;

    assign test_frame_end = valid && (h_cnt == 10'd639) &&
                            (v_cnt == 10'd479);

    generate
        if (TEST_BALL_ANIMATION) begin : test_ball_source
            logic [6:0] frame_count;
            logic [6:0] flight_frame;
            logic [7:0] intermission_frame_count;
            logic intermission_active;

            always_ff @(posedge pclk) begin
                if (rst) begin
                    frame_count <= 7'd0;
                    intermission_frame_count <= 8'd0;
                    intermission_active <= 1'b0;
                end else if (renderer_miss) begin
                    frame_count <= 7'd0;
                    intermission_frame_count <= 8'd0;
                    intermission_active <= 1'b1;
                end else if (test_frame_end) begin
                    if (intermission_active) begin
                        if (intermission_frame_count == TEST_INTERMISSION_FRAMES - 1) begin
                            frame_count <= 7'd0;
                            intermission_frame_count <= 8'd0;
                            intermission_active <= 1'b0;
                        end else begin
                            intermission_frame_count <= intermission_frame_count + 8'd1;
                        end
                    end else if (frame_count == TEST_CYCLE_FRAMES - 1) begin
                        frame_count <= 7'd0;
                    end else begin
                        frame_count <= frame_count + 7'd1;
                    end
                end
            end

            always_comb begin
                flight_frame = (frame_count < TEST_FLIGHT_FRAMES) ?
                               frame_count : TEST_FLIGHT_FRAMES;
                source_ball_x = 10'd300 + (flight_frame / 3);
                source_ball_y = 10'd195 + ((flight_frame * 7) / 6);

                if (intermission_active) begin
                    source_pitch_time_ms = 11'd0;
                end else if (frame_count <= TEST_HOLD_END_FRAME) begin
                    source_pitch_time_ms = frame_count * 11'd17;
                end else begin
                    source_pitch_time_ms = 11'd0;
                end
            end
        end else begin : live_ball_source
            always_comb begin
                source_ball_x = ball_x;
                source_ball_y = ball_y;
                source_pitch_time_ms = pitch_time_ms;
            end
        end
    endgenerate

    // Basys3 clock = 100 MHz. n=2 makes clk_div toggle at 25 MHz.
    clock_divider #(.n(2)) pixel_clock (
        .clk(clk),
        .clk_div(pclk)
    );

    vga_controller controller (
        .pclk(pclk),
        .reset(rst),
        .hsync(hsync),
        .vsync(vsync),
        .valid(valid),
        .h_cnt(h_cnt),
        .v_cnt(v_cnt)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            btnL_meta      <= 1'b0;
            btnL_sync      <= 1'b0;
            btnL_debounced <= 1'b0;
            btnL_count     <= '0;
            btnR_meta      <= 1'b0;
            btnR_sync      <= 1'b0;
            btnR_debounced <= 1'b0;
            btnR_count     <= '0;
        end else begin
            btnL_meta <= btnL;
            btnL_sync <= btnL_meta;

            if (btnL_sync == btnL_debounced) begin
                btnL_count <= '0;
            end else if (btnL_count == BTN_DEBOUNCE_CYCLES - 1) begin
                btnL_debounced <= btnL_sync;
                btnL_count <= '0;
            end else begin
                btnL_count <= btnL_count + 1'b1;
            end

            btnR_meta <= btnR;
            btnR_sync <= btnR_meta;

            if (btnR_sync == btnR_debounced) begin
                btnR_count <= '0;
            end else if (btnR_count == BTN_DEBOUNCE_CYCLES - 1) begin
                btnR_debounced <= btnR_sync;
                btnR_count <= '0;
            end else begin
                btnR_count <= btnR_count + 1'b1;
            end
        end
    end

    assign btnL_deb_one = btnL_pixel_sync && !btnL_pixel_d;
    assign btn_deb_one = btnR_pixel_sync && !btnR_pixel_d;

    always_ff @(posedge pclk) begin
        if (rst) begin
            image_x_meta <= 9'd120;
            image_y_meta <= 8'd129;
            image_x_sync <= 9'd120;
            image_y_sync <= 8'd129;
            ball_x_meta <= 10'd0;
            ball_y_meta <= 10'd0;
            pitch_time_meta <= 11'd0;
            ball_x_sync <= 10'd0;
            ball_y_sync <= 10'd0;
            pitch_time_sync <= 11'd0;
            frame_x      <= 9'd120;
            frame_y      <= 8'd129;
            frame_ball_x <= 10'd0;
            frame_ball_y <= 10'd0;
            frame_pitch_time_ms <= 11'd0;
            vsync_d      <= 1'b1;
            scene2_active <= 1'b0;
            frame_scene2 <= 1'b0;
            bat_hollow   <= 1'b1;
            frame_bat_hollow <= 1'b1;
            btnL_pixel_meta <= 1'b0;
            btnL_pixel_sync <= 1'b0;
            btnL_pixel_d <= 1'b0;
            btnR_pixel_meta <= 1'b0;
            btnR_pixel_sync <= 1'b0;
            btnR_pixel_d <= 1'b0;
        end else begin
            image_x_meta <= image_x;
            image_y_meta <= image_y;
            image_x_sync <= image_x_meta;
            image_y_sync <= image_y_meta;
            ball_x_meta <= source_ball_x;
            ball_y_meta <= source_ball_y;
            pitch_time_meta <= source_pitch_time_ms;
            ball_x_sync <= ball_x_meta;
            ball_y_sync <= ball_y_meta;
            pitch_time_sync <= pitch_time_meta;
            vsync_d      <= vsync;
            btnL_pixel_meta <= btnL_debounced;
            btnL_pixel_sync <= btnL_pixel_meta;
            btnL_pixel_d <= btnL_pixel_sync;
            btnR_pixel_meta <= btnR_debounced;
            btnR_pixel_sync <= btnR_pixel_meta;
            btnR_pixel_d <= btnR_pixel_sync;

            if (btnL_deb_one && scene2_active) begin
                scene2_active <= 1'b0;
                bat_hollow <= 1'b1;
            end else begin
                if (btn_deb_one && !scene2_active && bat_hollow)
                    bat_hollow <= 1'b0;
                if (renderer_hit)
                    scene2_active <= 1'b1;
                if (renderer_miss)
                    bat_hollow <= 1'b1;
            end

            // Sample the position during vertical blank for the next frame.
            if (vsync && !vsync_d) begin
                frame_x <= image_x_sync;
                frame_y <= image_y_sync;
                frame_ball_x <= ball_x_sync;
                frame_ball_y <= ball_y_sync;
                frame_pitch_time_ms <= pitch_time_sync;
                frame_scene2 <= scene2_active;
                frame_bat_hollow <= bat_hollow;
            end
        end
    end

    joystick #(
        .ZONE_CENTER_X(320),
        .ZONE_CENTER_Y(275),
        .ZONE_SIZE(110)
    ) joystick_inst (
        .clk(clk),
        .reset(rst),
        .miso(JSTK_MISO),
        .mosi(JSTK_MOSI),
        .sclk(JSTK_SCLK),
        .cs(JSTK_CS),
        .x_position(image_x),
        .y_position(image_y)
    );

    vga_render renderer (
        .pclk(pclk),
        .reset(rst),
        .valid(valid),
        .h_cnt(h_cnt),
        .v_cnt(v_cnt),
        .ball_x(frame_ball_x),
        .ball_y(frame_ball_y),
        .pitch_time_ms(frame_pitch_time_ms),
        .image_x(frame_x),
        .image_y(frame_y),
        .scene2(frame_scene2),
        .swing_pulse(btn_deb_one && !scene2_active && bat_hollow),
        .bat_hollow(frame_bat_hollow),
        .hit_pulse(renderer_hit),
        .miss_pulse(renderer_miss),
        .vga_r(vgaRed),
        .vga_g(vgaGreen),
        .vga_b(vgaBlue)
    );

    // Bits are up, left, right, down; diagonals light both relevant LEDs.
    always_comb begin
        LED[0] = image_y_sync < 8'd121;
        LED[1] = image_x_sync < 9'd112;
        LED[2] = image_x_sync > 9'd128;
        LED[3] = image_y_sync > 8'd137;
    end

endmodule

/*
logic               frame_tick;
    logic signed [10:0] traj_ball_x, traj_ball_y;
    logic [4:0]         traj_ball_r;
    logic               traj_pitch_active, traj_pitch_done;

    // 每幀最後一個有效 pixel 產生 1-clock 的 frame_tick
    assign frame_tick = valid && (h_cnt == 10'd639) && (v_cnt == 10'd479);

    trajectory_batter #(
        .PITCH_DELAY_FRAMES  (180), // 若要收到 pitch_start 立刻飛出，可設為 0
        .PITCH_TRAVEL_FRAMES (60)
    ) u_traj_batter (
        .clk          (pclk),
        .rst          (rst),
        .frame_tick   (frame_tick),
        .pitch_start  (pitch_start),     // 接來自 handshaking 的開始投球脈衝
        .pitch_reset  (renderer_miss),   // 揮空時重置
        .pitch_type   (frame_pitch_type),
        .aim_x        (frame_aim_x),
        .aim_y        (frame_aim_y),
        .ball_x       (traj_ball_x),
        .ball_y       (traj_ball_y),
        .ball_r       (traj_ball_r),
        .pitch_active (traj_pitch_active),
        .pitch_done   (traj_pitch_done)
    );
    */
    