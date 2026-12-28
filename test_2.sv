module batter #(
    parameter logic TEST_BALL_ANIMATION = 1'b0
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        JSTK_MISO,
    input  logic        btnL,
    input  logic        btnR,
    input  logic [15:0] sw,
    // 接收來自投手端的投球封包
    input  logic        pmod_valid_in,
    input  logic [5:0]  pmod_rx_data,
    output logic        pmod_ack_out,
    // 回傳 6-bit 打擊結果給投手端
    // bit[5]=1: {1'b1, hit_type[1:0], hit_direction[2:0]}
    // bit[5]=0: 6'd1=好球, 6'd2=壞球
    output logic        pmod_fb_valid,
    output logic [5:0]  pmod_fb_data,
    input  logic        pmod_fb_ack_in,
    // 搖桿與 VGA
    output logic        JSTK_MOSI,
    output logic        JSTK_SCLK,
    output logic        JSTK_CS,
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
    logic [2:0] renderer_hit_dir;
    logic [1:0] renderer_hit_type;
    logic       btnL_debounced;
    logic       btnR_debounced;
    logic       btnL_deb_one;
    logic       btn_deb_one;
    logic       debug_switch_meta;
    logic       debug_switch_sync;
    logic       frame_debug_mode;

    // 雙向回傳訊號 (25MHz -> 100MHz)
    logic       fb_tx_start;
    logic [5:0] fb_tx_data;
    logic       fb_tx_busy;
    logic [5:0] fb_result_pclk;
    logic       fb_toggle_pclk;
    logic       fb_toggle_meta, fb_toggle_sync, fb_toggle_seen;

    // 計分板與比賽狀態：投手(HOME) 3 : 2 打者(AWAY)、0 出局、無人上壘、0 好 0 壞
    logic [3:0] away_score;
    logic [3:0] home_score;
    logic [1:0] sb_balls;
    logic [1:0] sb_strikes;
    logic [1:0] sb_outs;
    logic [2:0] sb_bases;
    logic       swung_this_pitch;
    logic       is_strike_zone;
    logic       game_over;
    logic [1:0] game_result; // 0:進行中, 1:打者WIN, 2:打者LOSE, 3:TIE

    always_comb begin
        is_strike_zone = (source_aim_x >= 5'd9) && (source_aim_x <= 5'd23) &&
                         (source_aim_y >= 5'd9) && (source_aim_y <= 5'd23);
    end

    localparam integer BTN_DEBOUNCE_PCLK_CYCLES = 250000;
    localparam integer TEST_INTERMISSION_FRAMES = 60;
    localparam integer TEST_TIME_STEP_MS = 17;

    assign test_frame_end = valid && (h_cnt == 10'd639) && (v_cnt == 10'd479);
    assign packet_event   = packet_toggle_sync != packet_toggle_seen;

    handshake #(
        .WIDTH(6)
    ) batter_handshake (
        .clk          (clk),
        .rst          (rst),
        .tx_start     (fb_tx_start),
        .tx_data      (fb_tx_data),
        .tx_busy      (fb_tx_busy),
        .pmod_valid   (pmod_fb_valid),
        .pmod_tx_data (pmod_fb_data),
        .pmod_ack_in  (pmod_fb_ack_in),
        .rx_start     (link_rx_start),
        .rx_data      (link_rx_data),
        .pmod_valid_in(pmod_valid_in),
        .pmod_rx_data (pmod_rx_data),
        .pmod_ack_out (pmod_ack_out)
    );

    // 100MHz：接收投手端資料
    always_ff @(posedge clk) begin
        if (rst) begin
            link_packet_clk    <= 6'd0;
            link_packet_toggle <= 1'b0;
        end else if (link_rx_start) begin
            link_packet_clk    <= link_rx_data;
            link_packet_toggle <= ~link_packet_toggle;
        end
    end

    // 25MHz：打擊結果寫入 6-bit 回傳暫存
    always_ff @(posedge pclk) begin
        if (rst) begin
            fb_result_pclk <= 6'd0;
            fb_toggle_pclk <= 1'b0;
        end else if (!game_over) begin
            if (renderer_hit) begin
                fb_result_pclk <= {1'b1, renderer_hit_type, renderer_hit_dir};
                fb_toggle_pclk <= ~fb_toggle_pclk;
            end else if (renderer_miss) begin
                fb_result_pclk <= (swung_this_pitch || is_strike_zone) ? 6'd1 : 6'd2;
                fb_toggle_pclk <= ~fb_toggle_pclk;
            end
        end
    end

    // 100MHz：偵測 toggle 變化後觸發 handshake 回傳
    always_ff @(posedge clk) begin
        if (rst) begin
            fb_toggle_meta <= 1'b0;
            fb_toggle_sync <= 1'b0;
            fb_toggle_seen <= 1'b0;
            fb_tx_start    <= 1'b0;
            fb_tx_data     <= 6'd0;
        end else begin
            fb_tx_start    <= 1'b0;
            fb_toggle_meta <= fb_toggle_pclk;
            fb_toggle_sync <= fb_toggle_meta;
            if ((fb_toggle_sync != fb_toggle_seen) && !fb_tx_busy) begin
                fb_toggle_seen <= fb_toggle_sync;
                fb_tx_data     <= fb_result_pclk;
                fb_tx_start    <= 1'b1;
            end
        end
    end

    // 25MHz：雙人模式主控邏輯與一局逆轉規則
    always_ff @(posedge pclk) begin
        logic [3:0] next_away;
        logic [1:0] next_outs;
        logic [2:0] next_bases;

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

            away_score             <= 4'd2;   // 打者 2 分
            home_score             <= 4'd3;   // 投手 3 分
            sb_balls               <= 2'd0;
            sb_strikes             <= 2'd0;
            sb_outs                <= 2'd0;   // 0 出局
            sb_bases               <= 3'b000; // 無人上壘
            swung_this_pitch       <= 1'b0;
            game_over              <= 1'b0;
            game_result            <= 2'd0;
        end else begin
            live_pitch_start   <= 1'b0;
            packet_toggle_meta <= link_packet_toggle;
            packet_toggle_sync <= packet_toggle_meta;

            if (!game_over) begin
                if (btn_deb_one && !scene2_active && bat_hollow)
                    swung_this_pitch <= 1'b1;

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

                if (renderer_miss) begin
                    packet_active          <= 1'b0;
                    received_pitch_time_ms <= 11'd0;
                    next_away  = away_score;
                    next_outs  = sb_outs;
                    next_bases = sb_bases;

                    if (swung_this_pitch || is_strike_zone) begin
                        if (sb_strikes == 2'd2) begin
                            sb_strikes <= 2'd0;
                            sb_balls   <= 2'd0;
                            if (sb_outs == 2'd2) begin
                                next_outs = 2'd3;
                                sb_outs   <= 2'd3;
                            end else begin
                                next_outs = sb_outs + 2'd1;
                                sb_outs   <= next_outs;
                            end
                        end else begin
                            sb_strikes <= sb_strikes + 2'd1;
                        end
                    end else begin
                        if (sb_balls == 2'd3) begin
                            sb_balls   <= 2'd0;
                            sb_strikes <= 2'd0;
                            if (sb_bases == 3'b111) begin
                                next_away  = away_score + 4'd1;
                                away_score <= next_away;
                                sb_bases   <= 3'b111;
                            end else if (sb_bases[1:0] == 2'b11) begin
                                sb_bases <= 3'b111;
                            end else if (sb_bases[0]) begin
                                sb_bases <= {sb_bases[2], 2'b11};
                            end else begin
                                sb_bases <= {sb_bases[2:1], 1'b1};
                            end
                        end else begin
                            sb_balls <= sb_balls + 2'd1;
                        end
                    end

                    // 勝負判定
                    if (next_away > home_score) begin
                        game_over   <= 1'b1;
                        game_result <= 2'd1; // 打者 WIN
                    end else if (next_outs == 2'd3) begin
                        game_over <= 1'b1;
                        if (next_away == home_score)
                            game_result <= 2'd3; // TIE
                        else
                            game_result <= 2'd2; // 打者 LOSE
                    end
                    swung_this_pitch <= 1'b0;
                end else if (renderer_hit) begin
                    packet_active          <= 1'b0;
                    received_pitch_time_ms <= 11'd0;
                    sb_balls               <= 2'd0;
                    sb_strikes             <= 2'd0;
                    next_away  = away_score;
                    next_outs  = sb_outs;

                    if (renderer_hit_dir == 3'd1 || renderer_hit_dir == 3'd3) begin
                        // 安打：壘包各進一壘，三壘有人得分
                        if (sb_bases[2]) begin
                            next_away  = away_score + 4'd1;
                            away_score <= next_away;
                        end
                        sb_bases <= {sb_bases[1:0], 1'b1};
                    end else begin
                        // 出局
                        if (sb_outs == 2'd2) begin
                            next_outs = 2'd3;
                            sb_outs   <= 2'd3;
                        end else begin
                            next_outs = sb_outs + 2'd1;
                            sb_outs   <= next_outs;
                        end
                    end

                    // 勝負判定
                    if (next_away > home_score) begin
                        game_over   <= 1'b1;
                        game_result <= 2'd1; // 打者 WIN
                    end else if (next_outs == 2'd3) begin
                        game_over <= 1'b1;
                        if (next_away == home_score)
                            game_result <= 2'd3; // TIE
                        else
                            game_result <= 2'd2; // 打者 LOSE
                    end
                    swung_this_pitch <= 1'b0;
                end

                if (test_frame_end && packet_active && !renderer_hit &&
                    !renderer_miss) begin
                    received_pitch_time_ms <= received_pitch_time_ms +
                                              TEST_TIME_STEP_MS;
                end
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

    debounce #(.STABLE_CYCLES(BTN_DEBOUNCE_PCLK_CYCLES)) debounce_btnL (
        .pb_debounced(btnL_debounced), .pb(btnL), .clk(pclk), .reset(rst)
    );
    debounce #(.STABLE_CYCLES(BTN_DEBOUNCE_PCLK_CYCLES)) debounce_btnR (
        .pb_debounced(btnR_debounced), .pb(btnR), .clk(pclk), .reset(rst)
    );
    one_pulse pulse_btnL (.clk(pclk), .reset(rst), .pb_in(btnL_debounced), .pb_out(btnL_deb_one));
    one_pulse pulse_btnR (.clk(pclk), .reset(rst), .pb_in(btnR_debounced), .pb_out(btn_deb_one));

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
                    scene2_active <= 1'b0;
                    bat_hollow    <= 1'b1;
                end
                if (btn_deb_one && !scene2_active && bat_hollow)
                    bat_hollow <= 1'b0;
                if (renderer_hit)
                    scene2_active <= 1'b1;
                if (renderer_miss)
                    bat_hollow <= 1'b1;
            end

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
        .ZONE_SIZE(278),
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
        .swing_pulse(btn_deb_one && !scene2_active && bat_hollow && !game_over),
        .bat_hollow(frame_bat_hollow),
        .away_score(away_score),
        .home_score(home_score),
        .balls(sb_balls),
        .strikes(sb_strikes),
        .outs(sb_outs),
        .bases(sb_bases),
        .game_over(game_over),
        .game_result(game_result),
        .hit_pulse(renderer_hit),
        .miss_pulse(renderer_miss),
        .hit_dir_out(renderer_hit_dir),
        .hit_type_out(renderer_hit_type),
        .vga_r(vgaRed),
        .vga_g(vgaGreen),
        .vga_b(vgaBlue)
    );

    always_comb begin
        LED[0]     = image_y_sync < 8'd121;
        LED[1]     = image_x_sync < 9'd112;
        LED[2]     = image_x_sync > 9'd128;
        LED[3]     = image_y_sync > 8'd137;
        LED[9:4]   = link_rx_data;
        LED[11:10] = received_pitch_type;
        LED[13:12] = rx_field;
        LED[14]    = packet_active;
        LED[15]    = game_over;
    end

    SevenSegment sv(DISPLAY, DIGIT, received_pitch_time_ms, rst, clk);

endmodule

module batter_collision #(
    parameter integer BAT_WIDTH = 150,
    parameter integer BAT_HEIGHT = 15,
    parameter integer HITTABLE_PERCENT = 60,
    parameter integer SWING_WINDOW_START_MS = 750,
    parameter integer SWING_WINDOW_END_MS = 1250,
    parameter integer MISS_FRAMES = 12
) (
    input  logic        pclk,
    input  logic        reset,
    input  logic        swing_pulse,
    input  logic        scene2,
    input  logic        frame_end,
    input  logic [9:0]  ball_x,
    input  logic [9:0]  ball_y,
    input  logic [4:0]  ball_radius,
    input  logic [10:0] pitch_time_ms,
    input  logic [9:0]  bat_x,
    input  logic [8:0]  bat_y,
    output logic        hit_pulse,
    output logic        miss_pulse,
    output logic [2:0]  hit_direction,
    output logic [1:0]  hit_type
);

    logic ball_hits_bat;
    logic miss_pending;
    logic pitch_resolved;
    logic [3:0] miss_frame_count;
    localparam integer HITTABLE_WIDTH = (BAT_WIDTH * HITTABLE_PERCENT) / 100;
    localparam integer HIT_PART_WIDTH = HITTABLE_WIDTH / 5;

    always_comb begin
        ball_hits_bat = (pitch_time_ms != 0) &&
                        (ball_x + ball_radius >= bat_x) &&
                        (ball_x <= bat_x + HITTABLE_WIDTH + ball_radius) &&
                        (ball_y + ball_radius >= bat_y) &&
                        (ball_y <= bat_y + BAT_HEIGHT + ball_radius);
    end

    always_ff @(posedge pclk) begin
        if (reset) begin
            hit_pulse        <= 1'b0;
            miss_pulse       <= 1'b0;
            miss_pending     <= 1'b0;
            pitch_resolved   <= 1'b0;
            miss_frame_count <= 4'd0;
            hit_direction    <= 3'd2;
            hit_type         <= 2'd1;
        end else begin
            hit_pulse  <= 1'b0;
            miss_pulse <= 1'b0;

            if (pitch_time_ms < 11'd100)
                pitch_resolved <= 1'b0;

            if (scene2) begin
                miss_pending     <= 1'b0;
                pitch_resolved   <= 1'b0;
                miss_frame_count <= 4'd0;
            end else begin
                if (!pitch_resolved && !miss_pending) begin
                    if (swing_pulse) begin
                        if (ball_hits_bat &&
                            (pitch_time_ms >= SWING_WINDOW_START_MS) &&
                            (pitch_time_ms <= SWING_WINDOW_END_MS)) begin
                            hit_pulse      <= 1'b1;
                            pitch_resolved <= 1'b1;

                            if (ball_x < bat_x + HIT_PART_WIDTH)
                                hit_direction <= 3'd0;
                            else if (ball_x < bat_x + 2 * HIT_PART_WIDTH)
                                hit_direction <= 3'd1;
                            else if (ball_x < bat_x + 3 * HIT_PART_WIDTH)
                                hit_direction <= 3'd2;
                            else if (ball_x < bat_x + 4 * HIT_PART_WIDTH)
                                hit_direction <= 3'd3;
                            else
                                hit_direction <= 3'd4;

                            if (pitch_time_ms < 11'd920)
                                hit_type <= 2'd2; // 高飛
                            else if (pitch_time_ms <= 11'd1080)
                                hit_type <= 2'd1; // 平飛
                            else
                                hit_type <= 2'd0; // 滾地
                        end else begin
                            miss_pending     <= 1'b1;
                            pitch_resolved   <= 1'b1;
                            miss_frame_count <= 4'd0;
                        end
                    end else if (pitch_time_ms > SWING_WINDOW_END_MS) begin
                        miss_pending     <= 1'b1;
                        pitch_resolved   <= 1'b1;
                        miss_frame_count <= 4'd0;
                    end
                end

                if (miss_pending && frame_end) begin
                    if (miss_frame_count == MISS_FRAMES - 1) begin
                        miss_pulse       <= 1'b1;
                        miss_pending     <= 1'b0;
                        pitch_resolved   <= 1'b1;
                        miss_frame_count <= 4'd0;
                    end else begin
                        miss_frame_count <= miss_frame_count + 1'b1;
                    end
                end
            end
        end
    end

endmodule

module trajectory_batter #(
    parameter integer ZONE_CENTER_X       = 314,
    parameter integer ZONE_CENTER_Y       = 255,
    parameter integer PITCH_START_X       = 300,
    parameter integer PITCH_START_Y       = 152,
    parameter integer PITCH_DELAY_FRAMES  = 180,
    parameter integer PITCH_TRAVEL_FRAMES = 64
) (
    input  logic               clk,
    input  logic               rst,
    input  logic               frame_tick,
    input  logic               pitch_start,
    input  logic               pitch_reset,
    input  logic [1:0]         pitch_type,
    input  logic [4:0]         aim_x,
    input  logic [4:0]         aim_y,
    output logic signed [10:0] ball_x,
    output logic signed [10:0] ball_y,
    output logic [4:0]         ball_r,
    output logic               pitch_active,
    output logic               pitch_done
);

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1;
    localparam logic [1:0] PITCH_SPLIT  = 2'd2;
    localparam logic [1:0] PITCH_SINKER = 2'd3;

    logic [7:0]  delay_cnt;
    logic [6:0]  pitch_progress;
    logic        waiting_delay;
    logic [1:0]  cur_pitch_type;
    logic [4:0]  cur_aim_x, cur_aim_y;

    logic signed [10:0] pitch_target_x, pitch_target_y;
    logic signed [23:0] split_drop;
    logic signed [10:0] pitch_break_x, pitch_break_y;
    logic signed [18:0] pitch_dx, pitch_dy;
    logic signed [18:0] pitch_delta_x, pitch_delta_y;
    logic signed [18:0] progress_wide;

    always_comb begin
        pitch_target_x = $signed(ZONE_CENTER_X) - (($signed({1'b0, cur_aim_x}) - 11'sd16) <<< 3);
        pitch_target_y = $signed(ZONE_CENTER_Y) + (($signed({1'b0, cur_aim_y}) - 11'sd16) <<< 3);

        split_drop = $signed({1'b0, pitch_progress}) *
                     $signed({1'b0, pitch_progress}) *
                     $signed(7'd64 - pitch_progress);

        pitch_break_x = 11'sd0;
        pitch_break_y = 11'sd0;
        case (cur_pitch_type)
            PITCH_4SEAM:  begin pitch_break_x = 11'sd0;                pitch_break_y = 11'sd0; end
            PITCH_CURVE:  begin pitch_break_x = -(split_drop >>> 9);   pitch_break_y = -(split_drop >>> 10); end
            PITCH_SPLIT:  begin pitch_break_x = 11'sd0;                pitch_break_y = -(split_drop >>> 9); end
            PITCH_SINKER: begin pitch_break_x =  (split_drop >>> 9);   pitch_break_y = -(split_drop >>> 10); end
            default:      begin pitch_break_x = 11'sd0;                pitch_break_y = 11'sd0; end
        endcase

        pitch_delta_x = pitch_target_x - $signed(PITCH_START_X);
        pitch_delta_y = pitch_target_y - $signed(PITCH_START_Y);
        progress_wide = $signed({12'd0, pitch_progress});
        pitch_dx = (pitch_delta_x * progress_wide) >>> 6;
        pitch_dy = (pitch_delta_y * progress_wide) >>> 6;
    end

    always_ff @(posedge clk) begin
        if (rst || pitch_reset) begin
            delay_cnt      <= 8'd0;
            pitch_progress <= 7'd0;
            waiting_delay  <= 1'b0;
            pitch_active   <= 1'b0;
            pitch_done     <= 1'b0;
            cur_pitch_type <= PITCH_4SEAM;
            cur_aim_x      <= 5'd16;
            cur_aim_y      <= 5'd16;
            ball_x         <= $signed(PITCH_START_X);
            ball_y         <= $signed(PITCH_START_Y);
            ball_r         <= 5'd6;
        end else begin
            pitch_done <= 1'b0;

            if (pitch_start && !waiting_delay && !pitch_active) begin
                cur_pitch_type <= pitch_type;
                cur_aim_x      <= aim_x;
                cur_aim_y      <= aim_y;
                delay_cnt      <= 8'd0;
                pitch_progress <= 7'd0;
                ball_x         <= $signed(PITCH_START_X);
                ball_y         <= $signed(PITCH_START_Y);
                ball_r         <= 5'd6;

                if (PITCH_DELAY_FRAMES > 0) begin
                    waiting_delay <= 1'b1;
                    pitch_active  <= 1'b0;
                end else begin
                    waiting_delay <= 1'b0;
                    pitch_active  <= 1'b1;
                end
            end else if (frame_tick) begin
                if (waiting_delay) begin
                    if (delay_cnt < PITCH_DELAY_FRAMES - 1) begin
                        delay_cnt <= delay_cnt + 8'd1;
                    end else begin
                        waiting_delay  <= 1'b0;
                        pitch_active   <= 1'b1;
                        pitch_progress <= 7'd1;
                    end
                end else if (pitch_active) begin
                    if (pitch_progress < PITCH_TRAVEL_FRAMES) begin
                        pitch_progress <= pitch_progress + 7'd1;
                        ball_x         <= $signed(PITCH_START_X) + pitch_dx[10:0] + pitch_break_x;
                        ball_y         <= $signed(PITCH_START_Y) + pitch_dy[10:0] + pitch_break_y;
                        ball_r         <= 5'd6 + (pitch_progress >> 3);
                    end else begin
                        ball_x       <= pitch_target_x;
                        ball_y       <= pitch_target_y;
                        ball_r       <= 5'd14;
                        pitch_active <= 1'b0;
                        pitch_done   <= 1'b1;
                    end
                end
            end
        end
    end

endmodule

module vga_render #(
    parameter logic [191:0] BAT_UI_PALETTE = {
        12'h001, 12'h012, 12'h112, 12'h131,
        12'h132, 12'h134, 12'h142, 12'h333,
        12'h853, 12'hA64, 12'h784, 12'hB74,
        12'hC75, 12'h794, 12'h9A6, 12'hEED
    }
) (
    input  logic        pclk,
    input  logic        reset,
    input  logic        valid,
    input  logic [9:0]  h_cnt,
    input  logic [9:0]  v_cnt,
    input  logic [9:0]  ball_x,
    input  logic [9:0]  ball_y,
    input  logic [10:0] pitch_time_ms,
    input  logic [8:0]  image_x,
    input  logic [7:0]  image_y,
    input  logic [4:0]  aim_x,
    input  logic [4:0]  aim_y,
    input  logic        scene2,
    input  logic        debug_mode,
    input  logic        swing_pulse,
    input  logic        bat_hollow,

    input  logic [3:0]  away_score,
    input  logic [3:0]  home_score,
    input  logic [1:0]  balls,
    input  logic [1:0]  strikes,
    input  logic [1:0]  outs,
    input  logic [2:0]  bases,
    input  logic        game_over,
    input  logic [1:0]  game_result,

    output logic        hit_pulse,
    output logic        miss_pulse,
    output logic [2:0]  hit_dir_out,
    output logic [1:0]  hit_type_out,
    output logic [3:0]  vga_r,
    output logic [3:0]  vga_g,
    output logic [3:0]  vga_b
);

    localparam integer CANVAS_W = 640;
    localparam integer CANVAS_H = 480;
    localparam integer HIT_IMAGE_W = 200;
    localparam integer HIT_IMAGE_H = 150;
    localparam integer IMAGE_W = 150;
    localparam integer BAT_BITMAP_H = 15;
    localparam integer IMAGE_H = (BAT_BITMAP_H * 5 + 3) / 4;
    localparam integer HITTABLE_PERCENT = 60;
    localparam integer HITTABLE_WIDTH = (IMAGE_W * HITTABLE_PERCENT) / 100;
    localparam integer DEBUG_TRACE_POINTS = 17;
    localparam integer ZONE_CENTER_X = 314;
    localparam integer ZONE_CENTER_Y = 255;
    localparam integer ZONE_SIZE = 110;
    localparam integer ZONE_BORDER = 4;
    localparam integer BALL_RADIUS = 6;
    localparam integer BALL_HIT_START_Y = 390;

    localparam logic [2:0] HIT_FAR_LEFT  = 3'd0;
    localparam logic [2:0] HIT_MID_LEFT  = 3'd1;
    localparam logic [2:0] HIT_CENTER    = 3'd2;
    localparam logic [2:0] HIT_MID_RIGHT = 3'd3;
    localparam logic [2:0] HIT_FAR_RIGHT = 3'd4;

    logic [9:0] canvas_x;
    logic [8:0] canvas_y;
    logic [9:0] object_x;
    logic [8:0] object_y;
    logic [11:0] bat_addr;
    logic [11:0] bat_pixel;
    logic [14:0] hit_image_addr;
    logic [11:0] hit_image_pixel;
    logic [18:0] background_addr;
    logic [3:0] background_index;
    logic [11:0] background_color;
    logic [9:0] ball_dx;
    logic [9:0] ball_dy;
    logic [9:0] ball_center_x;
    logic [9:0] ball_center_y;
    logic [4:0] ball_radius;
    logic [7:0] ball_progress = 8'd0;
    logic [20:0] ball_distance_squared;
    logic [9:0] ball_radius_squared;
    logic [9:0] debug_marker_inner_radius;
    logic [9:0] debug_marker_outer_radius;
    logic [9:0] aim_marker_x;
    logic [8:0] aim_marker_y;
    logic [17:0] flight_x_product;
    logic signed [19:0] flight_y_product;
    logic [11:0] ball_shrink_product;
    logic [15:0] ball_curve_product;
    logic [9:0] flight_start_x;
    logic [9:0] flight_start_y;
    logic [9:0] flight_end_x;
    logic [9:0] flight_end_y;
    logic [9:0] flight_x_delta;
    logic signed [10:0] flight_y_delta;
    logic signed [10:0] flight_y_linear;
    logic signed [10:0] flight_y_value;
    logic [8:0] flight_curve_height;
    logic [9:0] flight_ball_x;
    logic [9:0] flight_ball_y;
    logic [2:0] hit_direction;
    logic [2:0] flight_direction;
    logic [1:0] hit_type;
    logic [1:0] flight_type;
    logic in_canvas;
    logic in_ball;
    logic in_hit_image;
    logic in_debug_hittable_region;
    logic in_debug_hittable_outline;
    logic in_debug_ball_marker;
    logic in_debug_aim_marker;
    logic in_debug_ball_red;
    logic in_debug_path_trace;
    logic in_wall_zone;
    logic [11:0] wall_zone_rgb;
    logic in_result_text;
    logic [11:0] result_text_rgb;
    logic in_gameover_text;
    logic [11:0] gameover_rgb;
    logic is_hit_result;
    logic in_sb;
    logic [11:0] sb_rgb;
    logic zone_border;
    logic in_object;
    logic background_valid_q;
    logic hit_image_q;
    logic zone_border_q;
    logic in_ball_q;
    logic in_object_q;
    logic bat_hollow_q;
    logic debug_mode_q;
    logic debug_hittable_q;
    logic debug_hittable_outline_q;
    logic debug_ball_marker_q;
    logic debug_aim_marker_q;
    logic debug_ball_red_q;
    logic debug_path_trace_q;
    logic in_wall_zone_q;
    logic [11:0] wall_zone_rgb_q;
    logic in_result_text_q;
    logic [11:0] result_text_rgb_q;
    logic in_gameover_text_q;
    logic [11:0] gameover_rgb_q;
    logic in_sb_q;
    logic [11:0] sb_rgb_q;
    logic frame_end;
    logic [9:0] trace_dx, trace_dy;
    logic [4:0] trajectory_trace_count;
    logic trajectory_trace_complete;
    logic [9:0] trajectory_trace_x [0:DEBUG_TRACE_POINTS-1];
    logic [9:0] trajectory_trace_y [0:DEBUG_TRACE_POINTS-1];
    integer trace_pixel_index;
    integer trace_store_index;

    assign hit_dir_out   = hit_direction;
    assign hit_type_out  = hit_type;
    assign frame_end     = valid && (h_cnt == CANVAS_W - 1) && (v_cnt == CANVAS_H - 1);
    assign is_hit_result = (flight_direction == HIT_MID_LEFT) || (flight_direction == HIT_MID_RIGHT);

    function automatic logic [4:0] font_row(input logic [7:0] ch, input logic [2:0] row);
        case (ch)
            "0": case (row) 0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10011;3:font_row=5'b10101;4:font_row=5'b11001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "1": case (row) 0:font_row=5'b00100;1:font_row=5'b01100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "2": case (row) 0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b00001;3:font_row=5'b00110;4:font_row=5'b01000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "3": case (row) 0:font_row=5'b11110;1:font_row=5'b00001;2:font_row=5'b00001;3:font_row=5'b01110;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "4": case (row) 0:font_row=5'b00010;1:font_row=5'b00110;2:font_row=5'b01010;3:font_row=5'b10010;4:font_row=5'b11111;5:font_row=5'b00010;6:font_row=5'b00010;default:font_row=5'b00000;endcase
            "5": case (row) 0:font_row=5'b11111;1:font_row=5'b10000;2:font_row=5'b11110;3:font_row=5'b00001;4:font_row=5'b00001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "6": case (row) 0:font_row=5'b01110;1:font_row=5'b10000;2:font_row=5'b11110;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "7": case (row) 0:font_row=5'b11111;1:font_row=5'b00001;2:font_row=5'b00010;3:font_row=5'b00100;4:font_row=5'b01000;5:font_row=5'b01000;6:font_row=5'b01000;default:font_row=5'b00000;endcase
            "8": case (row) 0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b01110;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "9": case (row) 0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b01111;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "A": case (row) 0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11111;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "B": case (row) 0:font_row=5'b11110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11110;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "E": case (row) 0:font_row=5'b11111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b11110;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "H": case (row) 0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11111;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "I": case (row) 0:font_row=5'b01110;1:font_row=5'b00100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "L": case (row) 0:font_row=5'b10000;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b10000;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "M": case (row) 0:font_row=5'b10001;1:font_row=5'b11011;2:font_row=5'b10101;3:font_row=5'b10101;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "N": case (row) 0:font_row=5'b10001;1:font_row=5'b11001;2:font_row=5'b10101;3:font_row=5'b10011;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "O": case (row) 0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "S": case (row) 0:font_row=5'b01111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b01110;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "T": case (row) 0:font_row=5'b11111;1:font_row=5'b00100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "U": case (row) 0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "W": case (row) 0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10101;4:font_row=5'b10101;5:font_row=5'b11011;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "Y": case (row) 0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b01010;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            default: font_row = 5'b00000;
        endcase
    endfunction

    blk_mem_bat_ui batter_background (.clka(pclk), .wea(1'b0), .addra(background_addr), .dina(4'd0), .douta(background_index));
    blk_mem_bat    batter_image      (.clka(pclk), .wea(1'b0), .addra(bat_addr),        .dina(12'h000), .douta(bat_pixel));
    blk_mem_bat_hit hit_background   (.clka(pclk), .wea(1'b0), .addra(hit_image_addr),  .dina(12'h000), .douta(hit_image_pixel));

    always_comb begin
        canvas_x = h_cnt;
        canvas_y = v_cnt[8:0];
        in_canvas = (canvas_x < CANVAS_W) && (canvas_y < CANVAS_H);
        object_x = {image_x, 1'b0};
        object_y = {image_y, 1'b0};
        background_addr = (canvas_y * 19'd640) + canvas_x;

        in_hit_image = scene2 && valid && in_canvas;
        hit_image_addr = 15'd0;
        if (in_hit_image)
            hit_image_addr = ((canvas_y * HIT_IMAGE_H) / CANVAS_H) * HIT_IMAGE_W +
                             ((canvas_x * HIT_IMAGE_W) / CANVAS_W);

        bat_addr = 12'd0;
        if ((canvas_x >= object_x) && (canvas_x < object_x + IMAGE_W) &&
            (canvas_y >= object_y) && (canvas_y < object_y + IMAGE_H))
            bat_addr = (((canvas_y - object_y) * BAT_BITMAP_H) / IMAGE_H) * IMAGE_W +
                       (IMAGE_W - 1 - canvas_x + object_x);

        zone_border =
            (canvas_x >= ZONE_CENTER_X - ZONE_SIZE / 2) &&
            (canvas_x < ZONE_CENTER_X + ZONE_SIZE / 2) &&
            (canvas_y >= ZONE_CENTER_Y - ZONE_SIZE / 2) &&
            (canvas_y < ZONE_CENTER_Y + ZONE_SIZE / 2) &&
            ((canvas_x < ZONE_CENTER_X - ZONE_SIZE / 2 + ZONE_BORDER) ||
             (canvas_x >= ZONE_CENTER_X + ZONE_SIZE / 2 - ZONE_BORDER) ||
             (canvas_y < ZONE_CENTER_Y - ZONE_SIZE / 2 + ZONE_BORDER) ||
             (canvas_y >= ZONE_CENTER_Y + ZONE_SIZE / 2 - ZONE_BORDER));

        aim_marker_x = ZONE_CENTER_X - (($signed({1'b0, aim_x}) - 11'sd16) <<< 3);
        aim_marker_y = ZONE_CENTER_Y + (($signed({1'b0, aim_y}) - 11'sd16) <<< 3);
        in_debug_aim_marker = debug_mode && !scene2 && valid &&
                              (canvas_x >= aim_marker_x - 10'd4) &&
                              (canvas_x <= aim_marker_x + 10'd4) &&
                              (canvas_y >= aim_marker_y - 9'd4) &&
                              (canvas_y <= aim_marker_y + 9'd4) &&
                              (((canvas_x >= aim_marker_x - 10'd1) &&
                                (canvas_x <= aim_marker_x + 10'd1)) ||
                               ((canvas_y >= aim_marker_y - 9'd1) &&
                                (canvas_y <= aim_marker_y + 9'd1)));

        ball_curve_product = {8'd0, ball_progress} * {8'd0, (8'd255 - ball_progress)};
        ball_shrink_product = {4'd0, ball_progress} * 4'd9;

        case (flight_direction)
            HIT_FAR_LEFT:  flight_end_x = 10'd64;
            HIT_MID_LEFT:  flight_end_x = 10'd192;
            HIT_CENTER:    flight_end_x = 10'd320;
            HIT_MID_RIGHT: flight_end_x = 10'd448;
            HIT_FAR_RIGHT: flight_end_x = 10'd576;
            default:       flight_end_x = 10'd320;
        endcase

        case (flight_type)
            2'd0: begin flight_end_y = 10'd300; flight_curve_height = ball_curve_product[14:10]; end
            2'd2: begin flight_end_y = 10'd170; flight_curve_height = ball_curve_product[14:6];  end
            default: begin flight_end_y = 10'd220; flight_curve_height = ball_curve_product[14:7]; end
        endcase

        flight_x_delta = (flight_end_x >= flight_start_x) ?
                         (flight_end_x - flight_start_x) : (flight_start_x - flight_end_x);
        flight_x_product = {10'd0, ball_progress} * {8'd0, flight_x_delta};
        flight_y_delta   = $signed({1'b0, flight_end_y}) - $signed({1'b0, flight_start_y});
        flight_y_product = $signed({{9{flight_y_delta[10]}}, flight_y_delta}) * $signed({12'd0, ball_progress});
        flight_y_linear  = $signed({1'b0, flight_start_y}) + (flight_y_product >>> 8);
        flight_y_value   = flight_y_linear - $signed({2'd0, flight_curve_height});
        if (ball_progress == 8'hFF) begin
            flight_ball_x = flight_end_x;
            flight_ball_y = flight_end_y;
        end else begin
            flight_ball_x = (flight_end_x >= flight_start_x) ?
                            (flight_start_x + flight_x_product[17:8]) :
                            (flight_start_x - flight_x_product[17:8]);
            flight_ball_y = flight_y_value[9:0];
        end
        ball_center_x = scene2 ? flight_ball_x : ball_x;
        ball_center_y = scene2 ? flight_ball_y : ball_y;

        if (scene2) begin
            ball_radius = 5'd14 - ball_shrink_product[11:8];
        end else begin
            ball_radius = BALL_RADIUS;
            if (pitch_time_ms >= 11'd1000)     ball_radius = 5'd14;
            else if (pitch_time_ms >= 11'd875) ball_radius = 5'd13;
            else if (pitch_time_ms >= 11'd750) ball_radius = 5'd12;
            else if (pitch_time_ms >= 11'd625) ball_radius = 5'd11;
            else if (pitch_time_ms >= 11'd500) ball_radius = 5'd10;
            else if (pitch_time_ms >= 11'd375) ball_radius = 5'd9;
            else if (pitch_time_ms >= 11'd250) ball_radius = 5'd8;
            else if (pitch_time_ms >= 11'd125) ball_radius = 5'd7;
        end

        ball_dx = (canvas_x >= ball_center_x) ? canvas_x - ball_center_x : ball_center_x - canvas_x;
        ball_dy = (canvas_y >= ball_center_y) ? canvas_y - ball_center_y : ball_center_y - canvas_y;
        ball_distance_squared = ({11'd0, ball_dx} * {11'd0, ball_dx}) + ({11'd0, ball_dy} * {11'd0, ball_dy});
        ball_radius_squared   = {5'd0, ball_radius} * {5'd0, ball_radius};

        in_ball   = valid && (scene2 || (pitch_time_ms != 0)) && (ball_distance_squared <= {11'd0, ball_radius_squared});
        in_object = (canvas_x >= object_x) && (canvas_x < object_x + IMAGE_W) &&
                    (canvas_y >= object_y) && (canvas_y < object_y + IMAGE_H);

        in_debug_hittable_region  = debug_mode && !scene2 && valid &&
                                    (canvas_x >= object_x) && (canvas_x < object_x + HITTABLE_WIDTH) &&
                                    (canvas_y >= object_y) && (canvas_y < object_y + IMAGE_H);
        in_debug_hittable_outline = in_debug_hittable_region &&
                                    ((canvas_x < object_x + 2) || (canvas_x >= object_x + HITTABLE_WIDTH - 2) ||
                                     (canvas_y < object_y + 2) || (canvas_y >= object_y + IMAGE_H - 2));

        debug_marker_inner_radius = {5'd0, ball_radius} + 10'd2;
        debug_marker_outer_radius = {5'd0, ball_radius} + 10'd8;
        in_debug_ball_marker = debug_mode && !scene2 && valid && (pitch_time_ms != 0) &&
                               (((ball_dy <= 10'd1) && (ball_dx >= debug_marker_inner_radius) && (ball_dx <= debug_marker_outer_radius)) ||
                                ((ball_dx <= 10'd1) && (ball_dy >= debug_marker_inner_radius) && (ball_dy <= debug_marker_outer_radius)));
        in_debug_ball_red = debug_mode && !scene2 && (pitch_time_ms >= 11'd750) && (pitch_time_ms <= 11'd1250);

        in_debug_path_trace = 1'b0;
        trace_dx = 10'd0; trace_dy = 10'd0;
        if (debug_mode && scene2 && valid) begin
            for (trace_pixel_index = 0; trace_pixel_index < DEBUG_TRACE_POINTS; trace_pixel_index = trace_pixel_index + 1) begin
                if (trace_pixel_index < trajectory_trace_count) begin
                    trace_dx = (canvas_x >= trajectory_trace_x[trace_pixel_index]) ?
                               canvas_x - trajectory_trace_x[trace_pixel_index] :
                               trajectory_trace_x[trace_pixel_index] - canvas_x;
                    trace_dy = (canvas_y >= trajectory_trace_y[trace_pixel_index]) ?
                               canvas_y - trajectory_trace_y[trace_pixel_index] :
                               trajectory_trace_y[trace_pixel_index] - canvas_y;
                    if ((trace_dx <= 10'd2) && (trace_dy <= 10'd2))
                        in_debug_path_trace = 1'b1;
                end
            end
        end
    end

    // 全壘打牆五格結果區 (Y: 165 ~ 235)
    always_comb begin
        logic [2:0] zone_idx, c_idx, c_col, c_row;
        logic [9:0] zx, zy;
        logic [7:0] wch;
        logic [4:0] wbits;
        logic       is_hit_zone;

        in_wall_zone  = 1'b0;
        wall_zone_rgb = 12'h000;

        if (scene2 && valid && !game_over && canvas_y >= 9'd165 && canvas_y < 9'd235) begin
            in_wall_zone = 1'b1;
            zone_idx     = canvas_x / 10'd128;
            zx           = canvas_x % 10'd128;
            zy           = canvas_y - 9'd165;
            is_hit_zone  = (zone_idx == 3'd1) || (zone_idx == 3'd3);

            if (zx < 10'd2 || zx >= 10'd126 || zy < 10'd2 || zy >= 10'd68)
                wall_zone_rgb = 12'hFFF;
            else
                wall_zone_rgb = is_hit_zone ? 12'h162 : 12'h811;

            if (zx >= 10'd28 && zx < 10'd100 && zy >= 10'd21 && zy < 10'd49) begin
                c_idx = (zx - 10'd28) / 10'd24;
                c_col = ((zx - 10'd28) % 10'd24) >> 2;
                c_row = (zy - 10'd21) >> 2;
                if (c_col < 3'd5) begin
                    if (is_hit_zone) begin
                        case (c_idx) 3'd0:wch="H";3'd1:wch="I";3'd2:wch="T";default:wch=" ";endcase
                    end else begin
                        case (c_idx) 3'd0:wch="O";3'd1:wch="U";3'd2:wch="T";default:wch=" ";endcase
                    end
                    wbits = font_row(wch, c_row);
                    if (wbits[4 - c_col]) wall_zone_rgb = 12'hFFF;
                end
            end
        end
    end

    // 畫面中上方 OUT / HIT
    always_comb begin
        logic [2:0] r_idx, r_col, r_row;
        logic [7:0] rch;
        logic [4:0] rbits;

        in_result_text  = 1'b0;
        result_text_rgb = 12'h000;

        if (scene2 && valid && !game_over &&
            canvas_x >= 10'd284 && canvas_x < 10'd356 &&
            canvas_y >= 9'd40   && canvas_y < 9'd68) begin
            r_idx = (canvas_x - 10'd284) / 10'd24;
            r_col = ((canvas_x - 10'd284) % 10'd24) >> 2;
            r_row = (canvas_y - 9'd40) >> 2;
            if (r_col < 3'd5) begin
                if (is_hit_result) begin
                    case (r_idx) 3'd0:rch="H";3'd1:rch="I";3'd2:rch="T";default:rch=" ";endcase
                    result_text_rgb = 12'h0F0;
                end else begin
                    case (r_idx) 3'd0:rch="O";3'd1:rch="U";3'd2:rch="T";default:rch=" ";endcase
                    result_text_rgb = 12'hF22;
                end
                rbits = font_row(rch, r_row);
                if (rbits[4 - r_col]) in_result_text = 1'b1;
            end
        end
    end

    // 比賽結束大字：WIN / LOSE / TIE（螢幕中央 8 倍放大）
    always_comb begin
        logic [9:0] gx, gy;
        logic [2:0] g_idx, g_col, g_row;
        logic [7:0] gch;
        logic [4:0] gbits;

        in_gameover_text = 1'b0;
        gameover_rgb     = 12'h000;
        gch              = " ";

        if (game_over && valid) begin
            // 4 字母 LOSE 寬 4*48=192 (X: 224~416), 3 字母 WIN/TIE 寬 3*48=144 (X: 248~392)
            // 高度 7*8=56 (Y: 212~268)
            if (game_result == 2'd2 && canvas_x >= 10'd224 && canvas_x < 10'd416 && canvas_y >= 9'd212 && canvas_y < 9'd268) begin
                gx = canvas_x - 10'd224; gy = canvas_y - 9'd212;
                g_idx = gx / 10'd48; g_col = (gx % 10'd48) >> 3; g_row = gy >> 3;
                if (g_col < 3'd5) begin
                    case (g_idx) 3'd0:gch="L";3'd1:gch="O";3'd2:gch="S";3'd3:gch="E";default:gch=" ";endcase
                    gbits = font_row(gch, g_row);
                    if (gbits[4 - g_col]) begin in_gameover_text = 1'b1; gameover_rgb = 12'hF22; end
                end
            end else if ((game_result == 2'd1 || game_result == 2'd3) && canvas_x >= 10'd248 && canvas_x < 10'd392 && canvas_y >= 9'd212 && canvas_y < 9'd268) begin
                gx = canvas_x - 10'd248; gy = canvas_y - 9'd212;
                g_idx = gx / 10'd48; g_col = (gx % 10'd48) >> 3; g_row = gy >> 3;
                if (g_col < 3'd5) begin
                    if (game_result == 2'd1) begin
                        case (g_idx) 3'd0:gch="W";3'd1:gch="I";3'd2:gch="N";default:gch=" ";endcase
                        gameover_rgb = 12'h0F0;
                    end else begin
                        case (g_idx) 3'd0:gch="T";3'd1:gch="I";3'd2:gch="E";default:gch=" ";endcase
                        gameover_rgb = 12'hFF0;
                    end
                    gbits = font_row(gch, g_row);
                    if (gbits[4 - g_col]) in_gameover_text = 1'b1;
                end
            end
        end
    end

    // 右下角轉播風格計分板
    always_comb begin
        logic [9:0] sx, sy, tx, ty;
        logic [2:0] char_idx, col_idx, row_idx;
        logic [7:0] ch;
        logic [4:0] bits;
        logic signed [10:0] bdx, bdy, ldx, ldy;

        in_sb  = 1'b0; sb_rgb = 12'h000; ch = 8'h20;

        if (valid && canvas_x >= 10'd460 && canvas_x < 10'd628 && canvas_y >= 9'd400 && canvas_y < 9'd470) begin
            in_sb = 1'b1;
            sx = canvas_x - 10'd460; sy = canvas_y - 9'd400;
            sb_rgb = 12'h123;

            if (sx == 10'd0 || sx == 10'd167 || sy == 10'd0 || sy == 10'd69) sb_rgb = 12'h89A;
            else if (sy == 10'd23 || sy == 10'd46) sb_rgb = 12'h567;
            else if (sy < 10'd23 && sx < 10'd116) begin
                if (sx < 10'd6) sb_rgb = 12'h02B;
                else if (sx >= 10'd84) begin
                    sb_rgb = 12'hFFF;
                    if (sx >= 10'd95 && sx < 10'd105 && sy >= 10'd5 && sy < 10'd19) begin
                        col_idx = (sx - 10'd95) >> 1; row_idx = (sy - 10'd5) >> 1;
                        ch = 8'h30 + {4'd0, away_score}; bits = font_row(ch, row_idx);
                        if (bits[4 - col_idx]) sb_rgb = 12'h000;
                    end
                end else begin
                    sb_rgb = 12'h234;
                    if (sx >= 10'd14 && sx < 10'd62 && sy >= 10'd5 && sy < 10'd19) begin
                        tx = sx - 10'd14; ty = sy - 10'd5;
                        char_idx = tx / 10'd12; col_idx = (tx % 10'd12) >> 1; row_idx = ty >> 1;
                        if (col_idx < 3'd5) begin
                            case (char_idx) 3'd0:ch="A";3'd1:ch="W";3'd2:ch="A";3'd3:ch="Y";default:ch=" ";endcase
                            bits = font_row(ch, row_idx); if (bits[4 - col_idx]) sb_rgb = 12'hFFF;
                        end
                    end
                end
            end else if (sy > 10'd23 && sy < 10'd46 && sx < 10'd116) begin
                if (sx < 10'd6) sb_rgb = 12'h06A;
                else if (sx >= 10'd84) begin
                    sb_rgb = 12'hFFF;
                    if (sx >= 10'd95 && sx < 10'd105 && sy >= 10'd28 && sy < 10'd42) begin
                        col_idx = (sx - 10'd95) >> 1; row_idx = (sy - 10'd28) >> 1;
                        ch = 8'h30 + {4'd0, home_score}; bits = font_row(ch, row_idx);
                        if (bits[4 - col_idx]) sb_rgb = 12'h000;
                    end
                end else begin
                    sb_rgb = 12'h234;
                    if (sx >= 10'd14 && sx < 10'd62 && sy >= 10'd28 && sy < 10'd42) begin
                        tx = sx - 10'd14; ty = sy - 10'd28;
                        char_idx = tx / 10'd12; col_idx = (tx % 10'd12) >> 1; row_idx = ty >> 1;
                        if (col_idx < 3'd5) begin
                            case (char_idx) 3'd0:ch="H";3'd1:ch="O";3'd2:ch="M";3'd3:ch="E";default:ch=" ";endcase
                            bits = font_row(ch, row_idx); if (bits[4 - col_idx]) sb_rgb = 12'hFFF;
                        end
                    end
                end
            end else if (sy < 10'd46 && sx >= 10'd116) begin
                sb_rgb = 12'h112;
                bdx = $signed({1'b0, sx}) - 11'sd142; bdy = $signed({1'b0, sy}) - 11'sd14;
                if ((bdx < 0 ? -bdx : bdx) + (bdy < 0 ? -bdy : bdy) <= 11'sd8) sb_rgb = bases[1] ? 12'hF11 : 12'hFFF;
                bdx = $signed({1'b0, sx}) - 11'sd131; bdy = $signed({1'b0, sy}) - 11'sd25;
                if ((bdx < 0 ? -bdx : bdx) + (bdy < 0 ? -bdy : bdy) <= 11'sd8) sb_rgb = bases[2] ? 12'hF11 : 12'hFFF;
                bdx = $signed({1'b0, sx}) - 11'sd153; bdy = $signed({1'b0, sy}) - 11'sd25;
                if ((bdx < 0 ? -bdx : bdx) + (bdy < 0 ? -bdy : bdy) <= 11'sd8) sb_rgb = bases[0] ? 12'hF11 : 12'hFFF;
            end else if (sy > 10'd46) begin
                sb_rgb = 12'h112;
                if (sx >= 10'd12 && sx < 10'd17 && sy >= 10'd54 && sy < 10'd61) begin bits = font_row("B", sy - 10'd54); if (bits[4 - (sx - 10'd12)]) sb_rgb = 12'hFFF; end
                else if (sx >= 10'd70 && sx < 10'd75 && sy >= 10'd54 && sy < 10'd61) begin bits = font_row("S", sy - 10'd54); if (bits[4 - (sx - 10'd70)]) sb_rgb = 12'hFFF; end
                else if (sx >= 10'd116 && sx < 10'd121 && sy >= 10'd54 && sy < 10'd61) begin bits = font_row("O", sy - 10'd54); if (bits[4 - (sx - 10'd116)]) sb_rgb = 12'hFFF; end

                ldy = $signed({1'b0, sy}) - 11'sd57;
                if (ldy >= -11'sd4 && ldy <= 11'sd4) begin
                    ldx = $signed({1'b0, sx}) - 11'sd28; if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18)) sb_rgb = (balls >= 2'd1) ? 12'h0E0 : 12'hFFF;
                    ldx = $signed({1'b0, sx}) - 11'sd40; if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18)) sb_rgb = (balls >= 2'd2) ? 12'h0E0 : 12'hFFF;
                    ldx = $signed({1'b0, sx}) - 11'sd52; if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18)) sb_rgb = (balls >= 2'd3) ? 12'h0E0 : 12'hFFF;
                    ldx = $signed({1'b0, sx}) - 11'sd86; if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18)) sb_rgb = (strikes >= 2'd1) ? 12'hFE0 : 12'hFFF;
                    ldx = $signed({1'b0, sx}) - 11'sd98; if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18)) sb_rgb = (strikes >= 2'd2) ? 12'hFE0 : 12'hFFF;
                    ldx = $signed({1'b0, sx}) - 11'sd132; if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18)) sb_rgb = (outs >= 2'd1) ? 12'hF11 : 12'hFFF;
                    ldx = $signed({1'b0, sx}) - 11'sd144; if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18)) sb_rgb = (outs >= 2'd2) ? 12'hF11 : 12'hFFF;
                end
            end
        end
    end

    always_comb begin
        background_color = BAT_UI_PALETTE[background_index * 12 +: 12];
    end

    always_ff @(posedge pclk) begin
        if (reset) begin
            ball_progress <= 8'd0; flight_start_x <= ZONE_CENTER_X; flight_start_y <= ZONE_CENTER_Y;
            flight_direction <= HIT_CENTER; flight_type <= 2'd1;
        end else begin
            if (hit_pulse) begin
                flight_start_x <= ball_center_x; flight_start_y <= BALL_HIT_START_Y;
                flight_direction <= hit_direction; flight_type <= hit_type;
            end
            if (scene2 && frame_end && (ball_progress != 8'hFF)) begin
                ball_progress <= (ball_progress >= 8'd254) ? 8'hFF : (ball_progress + 8'd2);
            end else if (!scene2) ball_progress <= 8'd0;
        end
    end

    always_ff @(posedge pclk) begin
        if (reset) begin trajectory_trace_count <= 5'd0; trajectory_trace_complete <= 1'b0; end
        else if (!scene2) begin trajectory_trace_count <= 5'd0; trajectory_trace_complete <= 1'b0; end
        else if (frame_end && !trajectory_trace_complete && ((ball_progress[3:0] == 4'd0) || (ball_progress == 8'hFF))) begin
            for (trace_store_index = DEBUG_TRACE_POINTS - 1; trace_store_index > 0; trace_store_index = trace_store_index - 1) begin
                trajectory_trace_x[trace_store_index] <= trajectory_trace_x[trace_store_index - 1];
                trajectory_trace_y[trace_store_index] <= trajectory_trace_y[trace_store_index - 1];
            end
            trajectory_trace_x[0] <= flight_ball_x; trajectory_trace_y[0] <= flight_ball_y;
            if (trajectory_trace_count < DEBUG_TRACE_POINTS) trajectory_trace_count <= trajectory_trace_count + 5'd1;
            if (ball_progress == 8'hFF) trajectory_trace_complete <= 1'b1;
        end
    end

    batter_collision #(.BAT_WIDTH(IMAGE_W), .BAT_HEIGHT(IMAGE_H), .HITTABLE_PERCENT(HITTABLE_PERCENT)) collision_detector (
        .pclk(pclk), .reset(reset), .swing_pulse(swing_pulse), .scene2(scene2), .frame_end(frame_end),
        .ball_x(ball_center_x), .ball_y(ball_center_y), .ball_radius(ball_radius),
        .pitch_time_ms(pitch_time_ms), .bat_x(object_x), .bat_y(object_y),
        .hit_pulse(hit_pulse), .miss_pulse(miss_pulse), .hit_direction(hit_direction), .hit_type(hit_type)
    );

    always_ff @(posedge pclk) begin
        if (reset) begin
            background_valid_q <= 1'b0; hit_image_q <= 1'b0; zone_border_q <= 1'b0; in_ball_q <= 1'b0;
            in_object_q <= 1'b0; bat_hollow_q <= 1'b0; debug_mode_q <= 1'b0; debug_hittable_q <= 1'b0;
            debug_hittable_outline_q <= 1'b0; debug_ball_marker_q <= 1'b0; debug_aim_marker_q <= 1'b0;
            debug_ball_red_q <= 1'b0; debug_path_trace_q <= 1'b0; in_wall_zone_q <= 1'b0;
            wall_zone_rgb_q <= 12'h000; in_result_text_q <= 1'b0; result_text_rgb_q <= 12'h000;
            in_gameover_text_q <= 1'b0; gameover_rgb_q <= 12'h000; in_sb_q <= 1'b0; sb_rgb_q <= 12'h000;
        end else begin
            background_valid_q <= valid && in_canvas; hit_image_q <= in_hit_image;
            zone_border_q <= valid && zone_border && !scene2; in_ball_q <= in_ball;
            in_object_q <= valid && in_object && !scene2; bat_hollow_q <= bat_hollow;
            debug_mode_q <= debug_mode; debug_hittable_q <= in_debug_hittable_region;
            debug_hittable_outline_q <= in_debug_hittable_outline; debug_ball_marker_q <= in_debug_ball_marker;
            debug_aim_marker_q <= in_debug_aim_marker; debug_ball_red_q <= in_debug_ball_red;
            debug_path_trace_q <= in_debug_path_trace; in_wall_zone_q <= in_wall_zone;
            wall_zone_rgb_q <= wall_zone_rgb; in_result_text_q <= in_result_text;
            result_text_rgb_q <= result_text_rgb; in_gameover_text_q <= in_gameover_text;
            gameover_rgb_q <= gameover_rgb; in_sb_q <= in_sb; sb_rgb_q <= sb_rgb;
        end
    end

    always_comb begin
        vga_r = 4'h0; vga_g = 4'h0; vga_b = 4'h0;
        if (background_valid_q) begin vga_r = background_color[11:8]; vga_g = background_color[7:4]; vga_b = background_color[3:0]; end
        if (zone_border_q) begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF; end
        if (hit_image_q) begin vga_r = hit_image_pixel[11:8]; vga_g = hit_image_pixel[7:4]; vga_b = hit_image_pixel[3:0]; end
        if (in_wall_zone_q) begin vga_r = wall_zone_rgb_q[11:8]; vga_g = wall_zone_rgb_q[7:4]; vga_b = wall_zone_rgb_q[3:0]; end
        if (debug_path_trace_q) begin vga_r = 4'h0; vga_g = 4'hF; vga_b = 4'hF; end
        if (in_ball_q) begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF; end
        if (in_object_q && bat_pixel != 12'hFFF && bat_pixel != 12'hFFE) begin
            if (bat_hollow_q) begin
                vga_r = ({1'b0, bat_pixel[11:8]} + {1'b0, vga_r}) >> 1;
                vga_g = ({1'b0, bat_pixel[7:4]} + {1'b0, vga_g}) >> 1;
                vga_b = ({1'b0, bat_pixel[3:0]} + {1'b0, vga_b}) >> 1;
            end else begin
                vga_r = bat_pixel[11:8]; vga_g = bat_pixel[7:4]; vga_b = bat_pixel[3:0];
            end
        end
        if (debug_hittable_q) begin
            if (debug_hittable_outline_q) begin vga_r = 4'h0; vga_g = 4'hF; vga_b = 4'h0; end
            else if (in_object_q && bat_pixel != 12'hFFF && bat_pixel != 12'hFFE) begin vga_r = vga_r >> 1; vga_g = 4'hF; vga_b = vga_b >> 1; end
        end
        if (debug_mode_q && in_ball_q) begin
            if (debug_ball_red_q) begin vga_r = 4'hF; vga_g = 4'h0; vga_b = 4'h0; end
            else begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF; end
        end
        if (debug_ball_marker_q) begin vga_r = 4'h0; vga_g = 4'hF; vga_b = 4'h0; end
        if (debug_aim_marker_q) begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'h0; end
        if (in_result_text_q) begin vga_r = result_text_rgb_q[11:8]; vga_g = result_text_rgb_q[7:4]; vga_b = result_text_rgb_q[3:0]; end
        if (in_sb_q) begin vga_r = sb_rgb_q[11:8]; vga_g = sb_rgb_q[7:4]; vga_b = sb_rgb_q[3:0]; end
        if (in_gameover_text_q) begin vga_r = gameover_rgb_q[11:8]; vga_g = gameover_rgb_q[7:4]; vga_b = gameover_rgb_q[3:0]; end
    end

endmodule