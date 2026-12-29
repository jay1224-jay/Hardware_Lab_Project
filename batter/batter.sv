module batter #(
    parameter logic TEST_BALL_ANIMATION = 1'b0
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        JSTK_MISO,
    input  logic        btnL,
    input  logic        btnR,
    input  logic [15:0] sw,
    // 接收來自投手端的投球封包 (5'd31 = 投手在封面按 btnR 準備完成)
    input  logic        pmod_valid_in,
    input  logic [5:0]  pmod_rx_data,
    output logic        pmod_ack_out,
    // 回傳 6-bit 結果給投手端
    // bit[5]=1: {1'b1, hit_type[1:0], hit_direction[2:0]}
    // bit[5]=0: 6'd1=好球, 6'd2=壞球, 6'd3=打者按btnL要求下一球, 6'd4=打者按btnR準備開始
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
    logic [9:0] h_cnt, v_cnt;
    logic       valid;
    logic [8:0] image_x, image_x_meta, image_x_sync, frame_x;
    logic [7:0] image_y, image_y_meta, image_y_sync, frame_y;
    logic [9:0] ball_x_meta, ball_y_meta, ball_x_sync, ball_y_sync, source_ball_x, source_ball_y, frame_ball_x, frame_ball_y;
    logic [10:0] pitch_time_meta, pitch_time_sync, source_pitch_time_ms, frame_pitch_time_ms;
    logic        link_rx_start;
    logic [5:0]  link_rx_data, link_packet_clk;
    logic        link_packet_toggle, packet_toggle_meta, packet_toggle_sync, packet_toggle_seen, packet_event;
    logic [4:0]  received_aim_x, received_aim_y, frame_aim_x, frame_aim_y, source_aim_x, source_aim_y;
    logic [1:0]  received_pitch_type, frame_pitch_type, source_pitch_type;
    logic [10:0] received_pitch_time_ms;
    logic [1:0]  rx_field;
    logic        packet_active, live_pitch_start;
    logic signed [10:0] live_ball_x, live_ball_y;
    logic        test_frame_end, vsync_d;
    logic        bat_hollow = 1'b1, frame_bat_hollow = 1'b1;
    logic        frame_scene2 = 1'b0, scene2_active = 1'b0;
    logic        renderer_hit, renderer_miss;
    logic [2:0]  renderer_hit_dir;
    logic [1:0]  renderer_hit_type;
    logic        btnL_debounced, btnR_debounced, btnL_deb_one, btn_deb_one;
    logic        debug_switch_meta, debug_switch_sync, frame_debug_mode;

    // 封面與準備狀態
    logic        in_title_screen, batter_ready, pitcher_ready;

    // 雙向回傳訊號 (25MHz -> 100MHz)
    logic        fb_tx_start, fb_tx_busy;
    logic [5:0]  fb_tx_data, fb_result_pclk;
    logic        fb_toggle_pclk, fb_toggle_meta, fb_toggle_sync, fb_toggle_seen;

    // 計分板與比賽狀態：投手(HOME) 3 : 2 打者(AWAY)、0 出局、無人上壘、0 好 0 壞
    logic [3:0]  away_score, home_score;
    logic [1:0]  sb_balls, sb_strikes, sb_outs;
    logic [2:0]  sb_bases;
    logic        swung_this_pitch, is_strike_zone;
    logic        game_over, game_over_pending;
    logic [6:0]  game_over_cnt;
    logic [1:0]  game_result; // 0:進行中, 1:打者WIN, 2:打者LOSE, 3:TIE

    // 等待按左鍵提示訊號
    logic        wait_btnL_prompt;
    logic [4:0]  prompt_blink_cnt;
    logic        prompt_blink_on;

    always_comb begin
        is_strike_zone = (source_aim_x >= 5'd9) && (source_aim_x <= 5'd23) &&
                         (source_aim_y >= 5'd9) && (source_aim_y <= 5'd23);
    end

    localparam integer BTN_DEBOUNCE_PCLK_CYCLES = 250000;
    localparam integer TEST_INTERMISSION_FRAMES = 60;
    localparam integer TEST_TIME_STEP_MS = 17;

    // 改用 vsync 下降緣作為每幀 (60Hz) 觸發訊號，確保閃爍與倒數穩定動作
    assign test_frame_end = vsync_d && !vsync;
    assign packet_event   = packet_toggle_sync != packet_toggle_seen;

    handshake #(.WIDTH(6)) batter_handshake (
        .clk(clk), .rst(rst),
        .tx_start(fb_tx_start), .tx_data(fb_tx_data), .tx_busy(fb_tx_busy),
        .pmod_valid(pmod_fb_valid), .pmod_tx_data(pmod_fb_data), .pmod_ack_in(pmod_fb_ack_in),
        .rx_start(link_rx_start), .rx_data(link_rx_data),
        .pmod_valid_in(pmod_valid_in), .pmod_rx_data(pmod_rx_data), .pmod_ack_out(pmod_ack_out)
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

    // 25MHz：打擊結果 / 準備 / 下一球 回傳
    always_ff @(posedge pclk) begin
        if (rst) begin
            fb_result_pclk <= 6'd0;
            fb_toggle_pclk <= 1'b0;
        end else if (in_title_screen) begin
            if (btn_deb_one && !batter_ready) begin
                fb_result_pclk <= 6'd4; // 打者準備完成
                fb_toggle_pclk <= ~fb_toggle_pclk;
            end
        end else if (!game_over && !game_over_pending) begin
            if (btnL_deb_one && !packet_active) begin
                fb_result_pclk <= 6'd3; // 打者按 btnL -> 通知投手回到選球畫面
                fb_toggle_pclk <= ~fb_toggle_pclk;
            end else if (renderer_hit) begin
                fb_result_pclk <= {1'b1, renderer_hit_type, renderer_hit_dir};
                fb_toggle_pclk <= ~fb_toggle_pclk;
            end else if (renderer_miss) begin
                fb_result_pclk <= (swung_this_pitch || is_strike_zone) ? 6'd1 : 6'd2;
                fb_toggle_pclk <= ~fb_toggle_pclk;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            fb_toggle_meta <= 1'b0; 
            fb_toggle_sync <= 1'b0; 
            fb_toggle_seen <= 1'b0;
            fb_tx_start <= 1'b0; 
            fb_tx_data <= 6'd0;
        end else begin
            fb_tx_start <= 1'b0;
            fb_toggle_meta <= fb_toggle_pclk;
            fb_toggle_sync <= fb_toggle_meta;
            if ((fb_toggle_sync != fb_toggle_seen) && !fb_tx_busy) begin
                fb_toggle_seen <= fb_toggle_sync;
                fb_tx_data     <= fb_result_pclk;
                fb_tx_start    <= 1'b1;
            end
        end
    end

    // 25MHz：主控邏輯
    always_ff @(posedge pclk) begin
        logic [3:0] next_away;
        logic [1:0] next_outs;

        if (rst) begin
            packet_toggle_meta <= 1'b0; 
            packet_toggle_sync <= 1'b0; 
            packet_toggle_seen <= 1'b0;
            received_aim_x <= 5'd16; 
            received_aim_y <= 5'd16; 
            received_pitch_type <= 2'd0;
            received_pitch_time_ms <= 11'd0; 
            rx_field <= 2'd0; 
            packet_active <= 1'b0; 
            live_pitch_start <= 1'b0;
            away_score <= 4'd2; 
            home_score <= 4'd3; 
            sb_balls <= 2'd0; 
            sb_strikes <= 2'd0; 
            sb_outs <= 2'd0; 
            sb_bases <= 3'b000;
            swung_this_pitch <= 1'b0; 
            game_over <= 1'b0; 
            game_over_pending <= 1'b0; 
            game_over_cnt <= 7'd0; 
            game_result <= 2'd0;
            in_title_screen <= 1'b1; 
            batter_ready <= 1'b0; 
            pitcher_ready <= 1'b0;
            wait_btnL_prompt <= 1'b0; 
            prompt_blink_cnt <= 5'd0; 
            prompt_blink_on <= 1'b0;
        end else begin
            live_pitch_start   <= 1'b0;
            packet_toggle_meta <= link_packet_toggle;
            packet_toggle_sync <= packet_toggle_meta;

            if (test_frame_end)
                prompt_blink_cnt <= prompt_blink_cnt + 5'd1;
            prompt_blink_on <= prompt_blink_cnt[3];

            // 延遲約 2 秒 (120 幀) 後才真正跳進全黑結束畫面
            if (game_over_pending && !game_over && test_frame_end) begin
                if (game_over_cnt == 7'd119) begin
                    game_over_pending <= 1'b0;
                    game_over         <= 1'b1;
                end else begin
                    game_over_cnt <= game_over_cnt + 7'd1;
                end
            end

            if (in_title_screen) begin
                if (btn_deb_one) batter_ready <= 1'b1;
                if (packet_event) begin
                    packet_toggle_seen <= packet_toggle_sync;
                    if (link_packet_clk[4:0] == 5'd31) pitcher_ready <= 1'b1;
                end
                if (batter_ready && pitcher_ready) begin
                    in_title_screen <= 1'b0;
                    rx_field        <= 2'd0;
                end
            end else if (!game_over && !game_over_pending) begin
                if (btnL_deb_one)
                    wait_btnL_prompt <= 1'b0;

                if (btn_deb_one && !scene2_active && bat_hollow)
                    swung_this_pitch <= 1'b1;

                if (packet_event) begin
                    packet_toggle_seen <= packet_toggle_sync;
                    case (rx_field)
                        2'd0: begin 
                            received_pitch_type <= link_packet_clk[1:0]; 
                            rx_field <= 2'd1; 
                        end
                        2'd1: begin 
                            received_aim_x <= link_packet_clk[4:0]; 
                            rx_field <= 2'd2; 
                        end
                        default: begin
                            received_aim_y <= link_packet_clk[4:0];
                            received_pitch_time_ms <= 11'd0;
                            packet_active <= 1'b1;
                            live_pitch_start <= 1'b1;
                            wait_btnL_prompt <= 1'b0;
                            swung_this_pitch <= 1'b0;
                            rx_field <= 2'd0;
                        end
                    endcase
                end

                if (renderer_miss) begin
                    packet_active <= 1'b0;
                    received_pitch_time_ms <= 11'd0;
                    wait_btnL_prompt <= 1'b1;
                    next_away = away_score;
                    next_outs = sb_outs;

                    if (swung_this_pitch || is_strike_zone) begin
                        if (sb_strikes == 2'd2) begin
                            sb_strikes <= 2'd0; 
                            sb_balls <= 2'd0;
                            if (sb_outs == 2'd2) begin 
                                next_outs = 2'd3; 
                                sb_outs <= 2'd3; 
                            end else begin 
                                next_outs = sb_outs + 2'd1; 
                                sb_outs <= next_outs; 
                            end
                        end else sb_strikes <= sb_strikes + 2'd1;
                    end else begin
                        if (sb_balls == 2'd3) begin
                            sb_balls <= 2'd0; 
                            sb_strikes <= 2'd0;
                            if (sb_bases == 3'b111) begin 
                                next_away = away_score + 4'd1; 
                                away_score <= next_away; 
                                sb_bases <= 3'b111; 
                            end
                            else if (sb_bases[1:0] == 2'b11) sb_bases <= 3'b111;
                            else if (sb_bases[0]) sb_bases <= {sb_bases[2], 2'b11};
                            else sb_bases <= {sb_bases[2:1], 1'b1};
                        end else sb_balls <= sb_balls + 2'd1;
                    end

                    if (next_away > home_score) begin
                        game_over_pending <= 1'b1; 
                        game_over_cnt <= 7'd0; 
                        game_result <= 2'd1;
                    end else if (next_outs == 2'd3) begin
                        game_over_pending <= 1'b1; 
                        game_over_cnt <= 7'd0; 
                        game_result <= (next_away == home_score) ? 2'd3 : 2'd2;
                    end
                    swung_this_pitch <= 1'b0;
                end else if (renderer_hit) begin
                    packet_active <= 1'b0;
                    received_pitch_time_ms <= 11'd0;
                    wait_btnL_prompt <= 1'b1;
                    sb_balls <= 2'd0; sb_strikes <= 2'd0;
                    next_away = away_score;
                    next_outs = sb_outs;

                    if (renderer_hit_dir == 3'd1 || renderer_hit_dir == 3'd2 || renderer_hit_dir == 3'd3) begin
                        if (sb_bases[2]) begin 
                            next_away = away_score + 4'd1; 
                            away_score <= next_away; 
                        end
                        sb_bases <= {sb_bases[1:0], 1'b1};
                    end else begin
                        if (sb_outs == 2'd2) begin 
                            next_outs = 2'd3; 
                            sb_outs <= 2'd3; 
                        end else begin 
                            next_outs = sb_outs + 2'd1; 
                            sb_outs <= next_outs; 
                        end
                    end

                    if (next_away > home_score) begin
                        game_over_pending <= 1'b1; 
                        game_over_cnt <= 7'd0; 
                        game_result <= 2'd1;
                    end else if (next_outs == 2'd3) begin
                        game_over_pending <= 1'b1; 
                        game_over_cnt <= 7'd0; 
                        game_result <= (next_away == home_score) ? 2'd3 : 2'd2;
                    end
                    swung_this_pitch <= 1'b0;
                end

                if (test_frame_end && packet_active && !renderer_hit && !renderer_miss)
                    received_pitch_time_ms <= received_pitch_time_ms + TEST_TIME_STEP_MS;
            end
        end
    end

    generate
        if (TEST_BALL_ANIMATION) begin : test_ball_source
            localparam logic [2:0] TEST_START_PITCH=3'd0, TEST_PITCHING=3'd1, TEST_WAIT_STRIKE=3'd2, TEST_INTERMISSION=3'd3, TEST_WAIT_HIT_SCENE=3'd4, TEST_HIT_SCENE=3'd5;
            logic [2:0] pitch_state; 
            logic [1:0] pitch_type; 
            logic [7:0] intermission_frame_count;
            logic [10:0] elapsed_pitch_ms; 
            logic pitch_start, trajectory_pitch_done;
            logic signed [10:0] trajectory_ball_x, trajectory_ball_y;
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
                end else case (pitch_state)
                    TEST_START_PITCH: begin 
                        pitch_state <= TEST_PITCHING; 
                        elapsed_pitch_ms <= 11'd0; 
                    end
                    TEST_PITCHING: begin 
                        if (test_frame_end) elapsed_pitch_ms <= elapsed_pitch_ms + TEST_TIME_STEP_MS; 
                        if (trajectory_pitch_done) pitch_state <= TEST_WAIT_STRIKE; 
                    end
                    TEST_WAIT_STRIKE: begin 
                        if (test_frame_end) elapsed_pitch_ms <= elapsed_pitch_ms + TEST_TIME_STEP_MS; 
                    end
                    TEST_INTERMISSION: begin 
                        if (test_frame_end) begin 
                            if (intermission_frame_count == TEST_INTERMISSION_FRAMES-1) begin 
                                pitch_state <= TEST_START_PITCH; 
                                intermission_frame_count <= 8'd0; 
                            end else intermission_frame_count <= intermission_frame_count + 8'd1; 
                        end 
                    end
                    TEST_WAIT_HIT_SCENE: if (frame_scene2) pitch_state <= TEST_HIT_SCENE;
                    TEST_HIT_SCENE: if (!frame_scene2) begin 
                        pitch_state <= TEST_INTERMISSION; 
                        intermission_frame_count <= 8'd0; 
                    end
                    default: pitch_state <= TEST_START_PITCH;
                endcase
            end
            always_comb begin 
                source_ball_x = trajectory_ball_x[9:0]; 
                source_ball_y = trajectory_ball_y[9:0]; 
                source_pitch_time_ms = elapsed_pitch_ms; 
                source_aim_x = 5'd16; 
                source_aim_y = 5'd16; 
                source_pitch_type = pitch_type; 
            end

            trajectory_batter #(.PITCH_DELAY_FRAMES(0), .PITCH_TRAVEL_FRAMES(64)) test_trajectory (
                .clk(pclk), .rst(rst), .frame_tick(test_frame_end), .pitch_start(pitch_start), .pitch_reset(renderer_hit || renderer_miss),
                .pitch_type(pitch_type), .aim_x(5'd16), .aim_y(5'd16), .ball_x(trajectory_ball_x), .ball_y(trajectory_ball_y), .ball_r(), .pitch_active(), .pitch_done(trajectory_pitch_done)
            );

        end else begin : live_ball_source
            trajectory_batter #(.PITCH_DELAY_FRAMES(0), .PITCH_TRAVEL_FRAMES(64)) live_trajectory (
                .clk(pclk), .rst(rst), .frame_tick(test_frame_end), .pitch_start(live_pitch_start), .pitch_reset(renderer_hit || renderer_miss),
                .pitch_type(received_pitch_type), .aim_x(received_aim_x), .aim_y(received_aim_y), .ball_x(live_ball_x), .ball_y(live_ball_y), .ball_r(), .pitch_active(), .pitch_done()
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

    clock_divider #(.n(2)) pixel_clock (.clk(clk), .clk_div(pclk));
    vga_controller controller (.pclk(pclk), .reset(rst), .hsync(hsync), .vsync(vsync), .valid(valid), .h_cnt(h_cnt), .v_cnt(v_cnt));
    debounce #(.STABLE_CYCLES(BTN_DEBOUNCE_PCLK_CYCLES)) debounce_btnL (.pb_debounced(btnL_debounced), .pb(btnL), .clk(pclk), .reset(rst));
    debounce #(.STABLE_CYCLES(BTN_DEBOUNCE_PCLK_CYCLES)) debounce_btnR (.pb_debounced(btnR_debounced), .pb(btnR), .clk(pclk), .reset(rst));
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
            frame_x <= 9'd120; 
            frame_y <= 8'd129; 
            frame_ball_x <= 10'd0; 
            frame_ball_y <= 10'd0;
            frame_pitch_time_ms <= 11'd0; 
            frame_aim_x <= 5'd16; 
            frame_aim_y <= 5'd16; 
            frame_pitch_type <= 2'd0;
            vsync_d <= 1'b1; 
            scene2_active <= 1'b0; 
            frame_scene2 <= 1'b0; 
            bat_hollow <= 1'b1; 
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
            vsync_d <= vsync;

            if (!in_title_screen && btnL_deb_one && scene2_active) begin 
                scene2_active <= 1'b0; 
                bat_hollow <= 1'b1; 
            end else if (!in_title_screen) begin
                if (live_pitch_start) begin 
                    scene2_active <= 1'b0; 
                    bat_hollow <= 1'b1; 
                end
                if (btn_deb_one && !scene2_active && bat_hollow) bat_hollow <= 1'b0;
                if (renderer_hit) scene2_active <= 1'b1;
                if (renderer_miss) bat_hollow <= 1'b1;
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

    logic jstk_reset;
    assign jstk_reset = rst || (!in_title_screen && btnL_deb_one);
    joystick #(.ZONE_CENTER_X(314), .ZONE_CENTER_Y(255), .ZONE_SIZE(278), .MOTION_THRESHOLD(18'sd8192)) joystick_inst (
        .clk(clk), .reset(jstk_reset), .miso(JSTK_MISO), .mosi(JSTK_MOSI), .sclk(JSTK_SCLK), .cs(JSTK_CS),
        .x_position(image_x), .y_position(image_y)
    );

    vga_render renderer (
        .pclk(pclk), .reset(rst), .valid(valid), .h_cnt(h_cnt), .v_cnt(v_cnt),
        .ball_x(frame_ball_x), .ball_y(frame_ball_y), .pitch_time_ms(frame_pitch_time_ms),
        .image_x(frame_x), .image_y(frame_y), .aim_x(frame_aim_x), .aim_y(frame_aim_y),
        .scene2(frame_scene2), .debug_mode(frame_debug_mode),
        .swing_pulse(btn_deb_one && !scene2_active && bat_hollow && !game_over && !game_over_pending && !in_title_screen),
        .bat_hollow(frame_bat_hollow),
        .away_score(away_score), .home_score(home_score), .balls(sb_balls), .strikes(sb_strikes), .outs(sb_outs), .bases(sb_bases),
        .in_title_screen(in_title_screen), .game_over(game_over), .game_result(game_result),
        .show_btnL_prompt(wait_btnL_prompt && prompt_blink_on && !game_over && !game_over_pending && !in_title_screen),
        .hit_pulse(renderer_hit), .miss_pulse(renderer_miss), .hit_dir_out(renderer_hit_dir), .hit_type_out(renderer_hit_type),
        .vga_r(vgaRed), .vga_g(vgaGreen), .vga_b(vgaBlue)
    );

    assign LED = {game_over, in_title_screen, batter_ready, pitcher_ready, rx_field, received_pitch_type, link_rx_data, image_y_sync < 8'd121, image_x_sync < 9'd112};
    SevenSegment sv(DISPLAY, DIGIT, received_pitch_time_ms, rst, clk);
endmodule