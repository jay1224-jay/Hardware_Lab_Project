module batter #(
    parameter logic TEST_BALL_ANIMATION = 1'b1
) (
    input  logic       clk,
    input  logic       rst,
    input  logic       JSTK_MISO,
    input  logic       btnL,
    input  logic       btnR,
    input  logic [15:0] sw,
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
    logic       debug_switch_meta;
    logic       debug_switch_sync;
    logic       frame_debug_mode;

    localparam integer BTN_DEBOUNCE_CYCLES = 1000000;
    localparam integer TEST_INTERMISSION_FRAMES = 180;
    localparam integer TEST_TIME_STEP_MS = 17;

    assign test_frame_end = valid && (h_cnt == 10'd639) &&
                            (v_cnt == 10'd479);

    generate
        if (TEST_BALL_ANIMATION) begin : test_ball_source
            localparam logic [2:0] TEST_START_PITCH = 3'd0;
            localparam logic [2:0] TEST_PITCHING = 3'd1;
            localparam logic [2:0] TEST_WAIT_STRIKE = 3'd2;
            localparam logic [2:0] TEST_INTERMISSION = 3'd3;
            localparam logic [2:0] TEST_WAIT_HIT_SCENE = 3'd4;
            localparam logic [2:0] TEST_HIT_SCENE = 3'd5;

            logic [2:0] pitch_state;
            logic [1:0] pitch_type;
            logic [7:0] intermission_frame_count;
            logic [10:0] elapsed_pitch_ms;
            logic pitch_start;
            logic signed [10:0] trajectory_ball_x;
            logic signed [10:0] trajectory_ball_y;
            logic trajectory_pitch_done;

            assign pitch_start = pitch_state == TEST_START_PITCH;

            always_ff @(posedge pclk) begin
                if (rst) begin
                    pitch_state <= TEST_START_PITCH;
                    pitch_type <= 2'd0;
                    intermission_frame_count <= 8'd0;
                    elapsed_pitch_ms <= 11'd0;
                end else if (renderer_miss) begin
                    pitch_state <= TEST_INTERMISSION;
                    pitch_type <= pitch_type + 2'd1;
                    intermission_frame_count <= 8'd0;
                    elapsed_pitch_ms <= 11'd0;
                end else if (renderer_hit) begin
                    pitch_state <= TEST_WAIT_HIT_SCENE;
                    pitch_type <= pitch_type + 2'd1;
                    elapsed_pitch_ms <= 11'd0;
                end else begin
                    case (pitch_state)
                        TEST_START_PITCH: begin
                            pitch_state <= TEST_PITCHING;
                            elapsed_pitch_ms <= 11'd0;
                        end
                        TEST_PITCHING: begin
                            if (test_frame_end)
                                elapsed_pitch_ms <= elapsed_pitch_ms + TEST_TIME_STEP_MS;
                            if (trajectory_pitch_done)
                                pitch_state <= TEST_WAIT_STRIKE;
                        end
                        TEST_WAIT_STRIKE: begin
                            if (test_frame_end)
                                elapsed_pitch_ms <= elapsed_pitch_ms + TEST_TIME_STEP_MS;
                        end
                        TEST_INTERMISSION: begin
                            if (test_frame_end) begin
                                if (intermission_frame_count == TEST_INTERMISSION_FRAMES - 1) begin
                                    pitch_state <= TEST_START_PITCH;
                                    intermission_frame_count <= 8'd0;
                                end else begin
                                    intermission_frame_count <= intermission_frame_count + 8'd1;
                                end
                            end
                        end
                        TEST_WAIT_HIT_SCENE: begin
                            if (frame_scene2)
                                pitch_state <= TEST_HIT_SCENE;
                        end
                        TEST_HIT_SCENE: begin
                            if (!frame_scene2) begin
                                pitch_state <= TEST_INTERMISSION;
                                intermission_frame_count <= 8'd0;
                            end
                        end
                        default: pitch_state <= TEST_START_PITCH;
                    endcase
                end
            end

            always_comb begin
                source_ball_x = trajectory_ball_x[9:0];
                source_ball_y = trajectory_ball_y[9:0];
                source_pitch_time_ms = elapsed_pitch_ms;
            end

            trajectory_batter #(
                .PITCH_DELAY_FRAMES(0),
                .PITCH_TRAVEL_FRAMES(60)
            ) test_trajectory (
                .clk(pclk),
                .rst(rst),
                .frame_tick(test_frame_end),
                .pitch_start(pitch_start),
                .pitch_reset(renderer_hit || renderer_miss),
                .pitch_type(pitch_type),
                .aim_x(5'd16),
                .aim_y(5'd16),
                .ball_x(trajectory_ball_x),
                .ball_y(trajectory_ball_y),
                .ball_r(),
                .pitch_active(),
                .pitch_done(trajectory_pitch_done)
            );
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
            debug_switch_meta <= 1'b0;
            debug_switch_sync <= 1'b0;
            frame_debug_mode <= 1'b0;
        end else begin
            debug_switch_meta <= sw[0];
            debug_switch_sync <= debug_switch_meta;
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
                frame_debug_mode <= debug_switch_sync;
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
        .debug_mode(frame_debug_mode),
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
