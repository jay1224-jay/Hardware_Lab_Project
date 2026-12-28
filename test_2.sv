module batter #(
    parameter logic TEST_BALL_ANIMATION = 1'b0
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        JSTK_MISO,
    input  logic        btnL,
    input  logic        btnR,
    input  logic [15:0] sw,
    input  logic        pmod_valid_in,
    input  logic [5:0]  pmod_rx_data,
    output logic        JSTK_MOSI,
    output logic        JSTK_SCLK,
    output logic        JSTK_CS,
    output logic        pmod_ack_out,
    output logic        hsync,
    output logic        vsync,
    output logic [3:0]  vgaRed,
    output logic [3:0]  vgaGreen,
    output logic [3:0]  vgaBlue,
    output logic [15:0] LED,
    output logic [6:0]  DISPLAY,
    output logic [3:0]  DIGIT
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
    logic        link_rx_start;
    logic [5:0]  link_rx_data;
    logic [5:0]  link_packet_clk;
    logic        link_packet_toggle;
    logic        packet_toggle_meta;
    logic        packet_toggle_sync;
    logic        packet_toggle_seen;
    logic        packet_event;
    logic [4:0]  received_aim_x;
    logic [4:0]  received_aim_y;
    logic [1:0]  received_pitch_type;
    logic [10:0] received_pitch_time_ms;
    logic [1:0]  rx_field;
    logic        packet_active;
    logic        live_pitch_start;
    logic signed [10:0] live_ball_x;
    logic signed [10:0] live_ball_y;
    logic test_frame_end;
    logic [8:0] frame_x;
    logic [7:0] frame_y;
    logic [9:0] frame_ball_x;
    logic [9:0] frame_ball_y;
    logic [10:0] frame_pitch_time_ms;
    logic [4:0] frame_aim_x;
    logic [4:0] frame_aim_y;
    logic [1:0] frame_pitch_type;
    logic [4:0] source_aim_x;
    logic [4:0] source_aim_y;
    logic [1:0] source_pitch_type;
    logic       vsync_d;
    logic       bat_hollow = 1'b1;
    logic       frame_bat_hollow = 1'b1;
    logic       frame_scene2 = 1'b0;
    logic       scene2_active = 1'b0;
    logic       renderer_hit;
    logic       renderer_miss;
    logic       btnL_debounced;
    logic       btnR_debounced;
    logic       btnL_deb_one;
    logic       btn_deb_one;
    logic       debug_switch_meta;
    logic       debug_switch_sync;
    logic       frame_debug_mode;

    // 右下角計分板狀態：初始 0:0、2 出局、滿壘、0 好球、0 壞球
    logic [3:0] away_score;
    logic [3:0] home_score;
    logic [1:0] sb_balls;
    logic [1:0] sb_strikes;
    logic [1:0] sb_outs;
    logic [2:0] sb_bases;
    logic       swung_this_pitch;
    logic       is_strike_zone;

    // 好球帶判斷（以進壘落點 aim_x, aim_y 與 <<< 2 位移計算）
    always_comb begin
        is_strike_zone = (source_aim_x >= 5'd3) && (source_aim_x <= 5'd29) &&
                         (source_aim_y >= 5'd3) && (source_aim_y <= 5'd29);
    end

    localparam integer BTN_DEBOUNCE_PCLK_CYCLES = 250000;
    localparam integer TEST_INTERMISSION_FRAMES = 60;
    localparam integer TEST_TIME_STEP_MS = 17;

    assign test_frame_end = valid && (h_cnt == 10'd639) &&
                            (v_cnt == 10'd479);
    assign packet_event = packet_toggle_sync != packet_toggle_seen;

    handshake #(
        .WIDTH(6)
    ) batter_handshake (
        .clk(clk),
        .rst(rst),
        .tx_start(1'b0),
        .tx_data(6'd0),
        .tx_busy(),
        .pmod_valid(),
        .pmod_tx_data(),
        .pmod_ack_in(1'b0),
        .rx_start(link_rx_start),
        .rx_data(link_rx_data),
        .pmod_valid_in(pmod_valid_in),
        .pmod_rx_data(pmod_rx_data),
        .pmod_ack_out(pmod_ack_out)
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            link_packet_clk <= 6'd0;
            link_packet_toggle <= 1'b0;
        end else if (link_rx_start) begin
            link_packet_clk <= link_rx_data;
            link_packet_toggle <= ~link_packet_toggle;
        end
    end

    always_ff @(posedge pclk) begin
        if (rst) begin
            packet_toggle_meta     <= 1'b0;
            packet_toggle_sync     <= 1'b0;
            packet_toggle_seen     <= 1'b0;
            received_aim_x         <= 5'd16;
            received_aim_y         <= 5'd16;
            received_pitch_type    <= 2'd0;
            received_pitch_time_ms <= 11'd0;
            rx_field               <= 2'd0;
            packet_active          <= 1'b0;
            live_pitch_start       <= 1'b0;

            // 初始狀態：0:0、2 出局、滿壘、0 好 0 壞
            away_score             <= 4'd0;
            home_score             <= 4'd0;
            sb_balls               <= 2'd0;
            sb_strikes             <= 2'd0;
            sb_outs                <= 2'd2;
            sb_bases               <= 3'b111;
            swung_this_pitch       <= 1'b0;
        end else begin
            live_pitch_start   <= 1'b0;
            packet_toggle_meta <= link_packet_toggle;
            packet_toggle_sync <= packet_toggle_meta;

            if (btn_deb_one && !scene2_active && bat_hollow)
                swung_this_pitch <= 1'b1;

            // 只有收到投手端傳來的 3 筆資料（球種、aim_x、aim_y）才會開始投球
            if (packet_event) begin
                packet_toggle_seen <= packet_toggle_sync;
                case (rx_field)
                    2'd0: begin
                        received_pitch_type <= link_packet_clk[1:0];
                        rx_field            <= 2'd1;
                    end
                    2'd1: begin
                        received_aim_x <= link_packet_clk[4:0];
                        rx_field       <= 2'd2;
                    end
                    default: begin
                        received_aim_y         <= link_packet_clk[4:0];
                        received_pitch_time_ms <= 11'd0;
                        packet_active          <= 1'b1;
                        live_pitch_start       <= 1'b1;
                        swung_this_pitch       <= 1'b0;
                        rx_field               <= 2'd0;
                    end
                endcase
            end

            // 沒打到：立刻清零時間、計算好壞球，停住等待投手端下一球
            if (renderer_miss) begin
                packet_active          <= 1'b0;
                received_pitch_time_ms <= 11'd0;

                if (swung_this_pitch || is_strike_zone) begin
                    if (sb_strikes == 2'd2) begin
                        sb_strikes <= 2'd0;
                        sb_balls   <= 2'd0;
                        sb_outs    <= 2'd2;
                        sb_bases   <= 3'b111;
                    end else begin
                        sb_strikes <= sb_strikes + 2'd1;
                    end
                end else begin
                    if (sb_balls == 2'd3) begin
                        sb_balls   <= 2'd0;
                        sb_strikes <= 2'd0;
                        sb_bases   <= 3'b111;
                        if (away_score < 4'd9)
                            away_score <= away_score + 4'd1;
                    end else begin
                        sb_balls <= sb_balls + 2'd1;
                    end
                end
                swung_this_pitch <= 1'b0;
            end else if (renderer_hit) begin
                // 打中：立刻清零時間、重置好壞球數，等待投手端下一球
                packet_active          <= 1'b0;
                received_pitch_time_ms <= 11'd0;
                sb_balls               <= 2'd0;
                sb_strikes             <= 2'd0;
                swung_this_pitch       <= 1'b0;
            end

            if (test_frame_end && packet_active && !renderer_hit &&
                !renderer_miss) begin
                received_pitch_time_ms <= received_pitch_time_ms +
                                          TEST_TIME_STEP_MS;
            end
        end
    end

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
                source_aim_x = 5'd16;
                source_aim_y = 5'd16;
                source_pitch_type = pitch_type;
            end

            trajectory_batter #(
                .PITCH_DELAY_FRAMES(0),
                .PITCH_TRAVEL_FRAMES(64)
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
            trajectory_batter #(
                .PITCH_DELAY_FRAMES(0),
                .PITCH_TRAVEL_FRAMES(64)
            ) live_trajectory (
                .clk(pclk),
                .rst(rst),
                .frame_tick(test_frame_end),
                .pitch_start(live_pitch_start),
                .pitch_reset(renderer_hit || renderer_miss),
                .pitch_type(received_pitch_type),
                .aim_x(received_aim_x),
                .aim_y(received_aim_y),
                .ball_x(live_ball_x),
                .ball_y(live_ball_y),
                .ball_r(),
                .pitch_active(),
                .pitch_done()
            );

            always_comb begin
                source_ball_x = live_ball_x[9:0];
                source_ball_y = live_ball_y[9:0];
                source_pitch_time_ms = received_pitch_time_ms;
                source_aim_x = received_aim_x;
                source_aim_y = received_aim_y;
                source_pitch_type = received_pitch_type;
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

    debounce #(
        .STABLE_CYCLES(BTN_DEBOUNCE_PCLK_CYCLES)
    ) debounce_btnL (
        .pb_debounced(btnL_debounced),
        .pb(btnL),
        .clk(pclk),
        .reset(rst)
    );

    debounce #(
        .STABLE_CYCLES(BTN_DEBOUNCE_PCLK_CYCLES)
    ) debounce_btnR (
        .pb_debounced(btnR_debounced),
        .pb(btnR),
        .clk(pclk),
        .reset(rst)
    );

    one_pulse pulse_btnL (
        .clk(pclk),
        .reset(rst),
        .pb_in(btnL_debounced),
        .pb_out(btnL_deb_one)
    );

    one_pulse pulse_btnR (
        .clk(pclk),
        .reset(rst),
        .pb_in(btnR_debounced),
        .pb_out(btn_deb_one)
    );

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
            frame_aim_x <= 5'd16;
            frame_aim_y <= 5'd16;
            frame_pitch_type <= 2'd0;
            vsync_d      <= 1'b1;
            scene2_active <= 1'b0;
            frame_scene2 <= 1'b0;
            bat_hollow   <= 1'b1;
            frame_bat_hollow <= 1'b1;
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

            if (btnL_deb_one && scene2_active) begin
                scene2_active <= 1'b0;
                bat_hollow    <= 1'b1;
            end else begin
                if (live_pitch_start) begin
                    scene2_active <= 1'b0; // 收到投手新球自動退出飛行畫面
                    bat_hollow    <= 1'b1;
                end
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
                frame_aim_x <= source_aim_x;
                frame_aim_y <= source_aim_y;
                frame_pitch_type <= source_pitch_type;
                frame_scene2 <= scene2_active;
                frame_bat_hollow <= bat_hollow;
                frame_debug_mode <= debug_switch_sync;
            end
        end
    end

    joystick #(
        .ZONE_CENTER_X(314),
        .ZONE_CENTER_Y(255),
        .ZONE_SIZE(110),
        .MOTION_THRESHOLD(18'sd8192)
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
        .aim_x(frame_aim_x),
        .aim_y(frame_aim_y),
        .scene2(frame_scene2),
        .debug_mode(frame_debug_mode),
        .swing_pulse(btn_deb_one && !scene2_active && bat_hollow),
        .bat_hollow(frame_bat_hollow),
        .away_score(away_score),
        .home_score(home_score),
        .balls(sb_balls),
        .strikes(sb_strikes),
        .outs(sb_outs),
        .bases(sb_bases),
        .hit_pulse(renderer_hit),
        .miss_pulse(renderer_miss),
        .vga_r(vgaRed),
        .vga_g(vgaGreen),
        .vga_b(vgaBlue)
    );

    // Bits are up, left, right, down; diagonals light both relevant LEDs.
    always_comb begin
        LED[0]     = image_y_sync < 8'd121;
        LED[1]     = image_x_sync < 9'd112;
        LED[2]     = image_x_sync > 9'd128;
        LED[3]     = image_y_sync > 8'd137;
        LED[9:4]   = link_rx_data;
        LED[11:10] = received_pitch_type;
        LED[13:12] = rx_field;
        LED[14]    = packet_active;
        LED[15]    = TEST_BALL_ANIMATION;
    end

    SevenSegment sv(
        DISPLAY,
        DIGIT,
        received_pitch_time_ms,
        rst,
        clk
    );

endmodule