module top_pitch_vga (
    input  logic clk, 
    input  logic rst, 
    input  logic btnR, 
    input  logic btnL,
    input  logic JSTK_MISO, 
    output logic JSTK_MOSI, 
    output logic JSTK_SCLK, 
    output logic JSTK_CS,
    output logic pmod_valid, 
    output logic [4:0] pmod_tx_data, 
    input  logic pmod_ack_in,
    input  logic pmod_fb_valid_in, 
    input  logic [5:0] pmod_fb_rx_data, 
    output logic pmod_fb_ack_out,
    output logic hsync, 
    output logic vsync,
    output logic [3:0] vgaRed, 
    output logic [3:0] vgaGreen, 
    output logic [3:0] vgaBlue,
    output logic [15:0] LED
);
    logic clk_25m;
    clock_divider #(.n(2)) clock_divider_25m (.clk(clk), .clk_div(clk_25m));

    logic [8:0] jstk_x; 
    logic [7:0] jstk_y; 
    logic [9:0] jstk_x_axis; 
    logic [7:0] jstk_y_axis; 
    logic [7:0] jstk_btn;
    joystick u_joystick (
        .clk(clk), .reset(rst), .miso(JSTK_MISO), .mosi(JSTK_MOSI), .sclk(JSTK_SCLK), .cs(JSTK_CS),
        .x_position(jstk_x), .y_position(jstk_y), .x_axis(jstk_x_axis), .y_axis(jstk_y_axis), .buttons(jstk_btn)
    );

    logic up_reg, down_reg, left_reg, right_reg, up, down, left, right;
    always_ff @(posedge clk_25m) begin
        if (rst) begin 
            up_reg <= 0; 
            up <= 0; 
            down_reg <= 0; 
            down <= 0; 
            left_reg <= 0; 
            left <= 0; 
            right_reg <= 0; 
            right <= 0; 
        end else begin
            up_reg <= (jstk_y_axis < 8'd116); 
            up <= up_reg;
            down_reg <= (jstk_y_axis > 8'd140); 
            down <= down_reg;
            left_reg <= (jstk_x_axis > 10'd552); 
            left <= left_reg;
            right_reg <= (jstk_x_axis < 10'd472);
            right <= right_reg;
        end
    end

    logic btnR_debounced, btnL_debounced, btnR_1pulse, btnL_1pulse;
    debounce debounce_btnR (.clk(clk_25m), .pb(btnR), .pb_debounced(btnR_debounced));
    debounce debounce_btnL (.clk(clk_25m), .pb(btnL), .pb_debounced(btnL_debounced));
    one_pulse onepulse_btnR (.clk(clk_25m), .pb_in(btnR_debounced), .pb_out(btnR_1pulse));
    one_pulse onepulse_btnL (.clk(clk_25m), .pb_in(btnL_debounced), .pb_out(btnL_1pulse));

    logic frame_tick, vsync_delay, valid; 
    logic [9:0] h_cnt, v_cnt;
    vga_controller u_vga (.pclk(clk_25m), .reset(rst), .hsync(hsync), .vsync(vsync), .valid(valid), .h_cnt(h_cnt), .v_cnt(v_cnt));
    always_ff @(posedge clk_25m) begin
        vsync_delay <= rst ? 1'b1 : vsync;
    end
    assign frame_tick = vsync_delay && !vsync;

    // 封面與控制狀態
    logic in_title_screen, pitcher_ready, batter_ready, next_pitch_pulse, ready_tx_req;
    logic [1:0] pitch_type; 
    logic [4:0] aim_x, aim_y; 
    logic pitch_start, pitch_done; 
    logic [2:0] pitch_state; 
    logic [15:0] pitcher_led;
    logic game_over, game_over_pending; 
    logic [6:0] game_over_cnt; 
    logic [1:0] game_result;

    pitcher_test u_pitcher (
        .clk(clk_25m), .rst(rst), .tick_60hz(frame_tick),
        .up(up), .down(down), .left(left), .right(right),
        .btn_confirm(btnR_1pulse && !game_over && !game_over_pending && !in_title_screen),
        .btn_cancel(btnL_1pulse && !game_over && !game_over_pending && !in_title_screen),
        .pitch_done(pitch_done), .next_pitch_pulse(next_pitch_pulse),
        .pitch_type(pitch_type), .aim_x(aim_x), .aim_y(aim_y),
        .pitch_start(pitch_start), .state_out(pitch_state), .LED(pitcher_led)
    );

    logic signed [10:0] ball_x, ball_y, trail_x [0:15], trail_y [0:15];
    logic [5:0] ball_r; 
    logic pitch_active; 
    logic [15:0] trail_valid;

    trajectory_test u_traj (
        .clk(clk_25m), .rst(rst), .frame_tick(frame_tick), .pitch_start(pitch_start),
        .pitch_type(pitch_type), .aim_x(aim_x), .aim_y(aim_y),
        .ball_x(ball_x), .ball_y(ball_y), .ball_r(ball_r),
        .pitch_active(pitch_active), .pitch_done(pitch_done),
        .trail_x(trail_x), .trail_y(trail_y), .trail_valid(trail_valid)
    );

    // 記分板狀態與 6-bit 回傳解包
    logic [3:0] away_score, home_score; 
    logic [1:0] sb_balls, sb_strikes, sb_outs; 
    logic [2:0] sb_bases;
    logic fb_rx_start; 
    logic [5:0] fb_rx_data, fb_data_clk; 
    logic fb_rx_toggle, fb_rx_meta, fb_rx_sync, fb_rx_seen;
    logic hit_anim_active, hit_result_show, hit_result_is_hit; 
    logic [6:0] hit_anim_cnt; 
    logic [2:0] hit_anim_dir; 
    logic [1:0] hit_anim_type;
    logic signed [10:0] hit_ball_x, hit_ball_y; 
    logic [5:0] hit_ball_r;

    always_comb begin
        case (hit_anim_dir)
            3'd0: hit_ball_x = 11'sd367 + $signed({4'd0, hit_anim_cnt} << 2);
            3'd1: hit_ball_x = 11'sd367 + $signed({4'd0, hit_anim_cnt} << 1);
            3'd2: hit_ball_x = 11'sd367;
            3'd3: hit_ball_x = 11'sd367 - $signed({4'd0, hit_anim_cnt} << 1);
            3'd4: hit_ball_x = 11'sd367 - $signed({4'd0, hit_anim_cnt} << 2);
            default: hit_ball_x = 11'sd367;
        endcase
        case (hit_anim_type)
            2'd0: begin 
                hit_ball_y = 11'sd250 + $signed({4'd0, hit_anim_cnt} << 1); 
                hit_ball_r = 6'd8 + (hit_anim_cnt >> 2); 
            end
            2'd2: begin 
                hit_ball_y = 11'sd250 - $signed({4'd0, hit_anim_cnt} << 2); 
                hit_ball_r = 6'd8 + (hit_anim_cnt >> 4); 
            end
            default: begin 
                hit_ball_y = 11'sd250 - $signed({4'd0, hit_anim_cnt} << 1); 
                hit_ball_r = 6'd8 + (hit_anim_cnt >> 3); 
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin 
            fb_data_clk <= 6'd0; 
            fb_rx_toggle <= 1'b0; 
        end else if (fb_rx_start) begin 
            fb_data_clk <= fb_rx_data; 
            fb_rx_toggle <= ~fb_rx_toggle; 
        end
    end

    always_ff @(posedge clk_25m) begin
        logic [3:0] next_away; 
        logic [1:0] next_outs; 
        logic [2:0] fb_dir; 
        logic [1:0] fb_type;
        if (rst) begin
            fb_rx_meta <= 0; 
            fb_rx_sync <= 0; 
            fb_rx_seen <= 0;
            away_score <= 4'd2; 
            home_score <= 4'd3; 
            sb_balls <= 0; 
            sb_strikes <= 0; 
            sb_outs <= 0; 
            sb_bases <= 3'b000;
            hit_anim_active <= 0; 
            hit_result_show <= 0; 
            hit_result_is_hit <= 0; 
            hit_anim_cnt <= 0; 
            hit_anim_dir <= 3'd2; 
            hit_anim_type <= 2'd1;
            game_over <= 0; 
            game_over_pending <= 0; 
            game_over_cnt <= 0; 
            game_result <= 0;
            in_title_screen <= 1'b1; 
            pitcher_ready <= 0; 
            batter_ready <= 0; 
            next_pitch_pulse <= 0; 
            ready_tx_req <= 0;
        end else begin
            fb_rx_meta <= fb_rx_toggle; 
            fb_rx_sync <= fb_rx_meta;
            next_pitch_pulse <= 1'b0; 
            ready_tx_req <= 1'b0;

            // 延遲約 2 秒 (120 幀) 後才跳進全黑結束畫面
            if (game_over_pending && !game_over && frame_tick) begin
                if (game_over_cnt == 7'd119) begin
                    game_over_pending <= 1'b0;
                    game_over         <= 1'b1;
                end else begin
                    game_over_cnt <= game_over_cnt + 7'd1;
                end
            end

            if (in_title_screen && btnR_1pulse && !pitcher_ready) begin
                pitcher_ready <= 1'b1;
                ready_tx_req  <= 1'b1;
            end
            if (in_title_screen && pitcher_ready && batter_ready) in_title_screen <= 1'b0;

            if (pitch_start || (pitch_state == 3'd0 && !hit_anim_active)) hit_result_show <= 1'b0;
            if (hit_anim_active && frame_tick) begin
                if (hit_anim_cnt < 7'd63) hit_anim_cnt <= hit_anim_cnt + 7'd1;
                else hit_anim_active <= 1'b0;
            end

            if (fb_rx_sync != fb_rx_seen) begin
                fb_rx_seen <= fb_rx_sync;
                if (fb_data_clk == 6'd4) batter_ready <= 1'b1;
                else if (fb_data_clk == 6'd3) next_pitch_pulse <= 1'b1;
                else if (!game_over && !game_over_pending) begin
                    next_away = away_score; 
                    next_outs = sb_outs;
                    if (fb_data_clk[5]) begin
                        fb_type = fb_data_clk[4:3]; 
                        fb_dir = fb_data_clk[2:0];
                        hit_anim_active <= 1'b1; 
                        hit_anim_cnt <= 7'd0; 
                        hit_anim_dir <= fb_dir; 
                        hit_anim_type <= fb_type;
                        hit_result_show <= 1'b1; 
                        sb_balls <= 2'd0; 
                        sb_strikes <= 2'd0;
                        if (fb_dir == 3'd1 || fb_dir == 3'd2 || fb_dir == 3'd3) begin
                            hit_result_is_hit <= 1'b1;
                            if (sb_bases[2]) begin 
                                next_away = away_score + 4'd1; 
                                away_score <= next_away; 
                            end sb_bases <= {sb_bases[1:0], 1'b1};
                        end else begin
                            hit_result_is_hit <= 1'b0;
                            if (sb_outs == 2'd2) begin 
                                next_outs = 2'd3; 
                                sb_outs <= 2'd3; 
                            end else begin 
                                next_outs = sb_outs + 2'd1; 
                                sb_outs <= next_outs; 
                            end
                        end
                    end else if (fb_data_clk == 6'd1) begin
                        if (sb_strikes == 2'd2) begin
                            sb_strikes <= 2'd0; 
                            sb_balls <= 2'd0; 
                            hit_result_show <= 1'b1; 
                            hit_result_is_hit <= 1'b0;
                            if (sb_outs == 2'd2) begin 
                                next_outs = 2'd3; 
                                sb_outs <= 2'd3; 
                            end else begin 
                                next_outs = sb_outs + 2'd1; 
                                sb_outs <= next_outs; 
                            end
                        end else sb_strikes <= sb_strikes + 2'd1;
                    end else if (fb_data_clk == 6'd2) begin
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
                        game_result <= 2'd2;
                    end else if (next_outs == 2'd3) begin
                        game_over_pending <= 1'b1; 
                        game_over_cnt <= 7'd0; 
                        game_result <= (next_away == home_score) ? 2'd3 : 2'd1;
                    end
                end
            end
        end
    end

    renderer u_render (
        .clk_25m(clk_25m), .rst(rst), .frame_tick(frame_tick), .video_on(valid), .px(h_cnt), .py(v_cnt),
        .pitch_type(pitch_type), .aim_x(aim_x), .aim_y(aim_y), .ball_x(ball_x), .ball_y(ball_y), .ball_r(ball_r),
        .pitch_active(pitch_active), .pitch_state(pitch_state), .trail_x(trail_x), .trail_y(trail_y), .trail_valid(trail_valid),
        .away_score(away_score), .home_score(home_score), .balls(sb_balls), .strikes(sb_strikes), .outs(sb_outs), .bases(sb_bases),
        .hit_anim_active(hit_anim_active), .hit_result_show(hit_result_show), .hit_result_is_hit(hit_result_is_hit),
        .hit_ball_x(hit_ball_x), .hit_ball_y(hit_ball_y), .hit_ball_r(hit_ball_r),
        .in_title_screen(in_title_screen), .game_over(game_over), .game_result(game_result),
        .vgaRed(vgaRed), .vgaGreen(vgaGreen), .vgaBlue(vgaBlue)
    );

    logic pitch_start_r1, pitch_start_r2, pitch_start_r3, ready_r1, ready_r2, ready_r3;
    always_ff @(posedge clk) begin
        if (rst) begin 
            pitch_start_r1 <= 0; 
            pitch_start_r2 <= 0; 
            pitch_start_r3 <= 0; 
            ready_r1 <= 0; 
            ready_r2 <= 0; 
            ready_r3 <= 0; 
        end else begin
            pitch_start_r1 <= pitch_start; 
            pitch_start_r2 <= pitch_start_r1; 
            pitch_start_r3 <= pitch_start_r2;
            ready_r1 <= ready_tx_req; 
            ready_r2 <= ready_r1; 
            ready_r3 <= ready_r2;
        end
    end
    wire pitch_start_100m = pitch_start_r2 && !pitch_start_r3;
    wire ready_tx_100m    = ready_r2 && !ready_r3;

    typedef enum logic [2:0] { SEND_IDLE=3'd0, SEND_TYPE=3'd1, SEND_AIM_X=3'd2, SEND_AIM_Y=3'd3, SEND_READY=3'd4 } send_state_t;
    send_state_t send_state; 
    logic tx_start, tx_busy, tx_busy_seen; 
    logic [4:0] tx_data, latched_x, latched_y; 
    logic [1:0] latched_type;

    always_ff @(posedge clk) begin
        if (rst) begin 
            send_state <= SEND_IDLE; 
            tx_start <= 0; tx_data <= 0; 
            tx_busy_seen <= 0; 
            latched_type <= 0; 
            latched_x <= 5'd16; 
            latched_y <= 5'd16; 
        end else begin
            tx_start <= 1'b0;
            case (send_state)
                SEND_IDLE: begin
                    tx_busy_seen <= 1'b0;
                    if (ready_tx_100m) send_state <= SEND_READY;
                    else if (pitch_start_100m) begin 
                        latched_type <= pitch_type; 
                        latched_x <= aim_x; 
                        latched_y <= aim_y; 
                        send_state <= SEND_TYPE; 
                    end
                end
                SEND_READY: begin 
                    if (!tx_busy_seen) begin 
                        if (!tx_busy) begin 
                            tx_data <= 5'd31; 
                            tx_start <= 1'b1; 
                        end else tx_busy_seen <= 1'b1; 
                    end else if (!tx_busy) begin 
                        tx_busy_seen <= 1'b0; 
                        send_state <= SEND_IDLE; 
                    end 
                end
                SEND_TYPE:  begin 
                    if (!tx_busy_seen) begin 
                        if (!tx_busy) begin 
                            tx_data <= {3'd0, latched_type}; 
                            tx_start <= 1'b1; 
                        end else tx_busy_seen <= 1'b1; 
                    end else if (!tx_busy) begin 
                        tx_busy_seen <= 1'b0; 
                        send_state <= SEND_AIM_X; 
                    end 
                end
                SEND_AIM_X: begin 
                    if (!tx_busy_seen) begin 
                        if (!tx_busy) begin 
                            tx_data <= latched_x; 
                            tx_start <= 1'b1; 
                        end else tx_busy_seen <= 1'b1; 
                    end else if (!tx_busy) begin 
                        tx_busy_seen <= 1'b0; 
                        send_state <= SEND_AIM_Y; 
                    end 
                end
                SEND_AIM_Y: begin 
                    if (!tx_busy_seen) begin 
                        if (!tx_busy) begin 
                            tx_data <= latched_y; 
                            tx_start <= 1'b1; 
                        end else tx_busy_seen <= 1'b1; 
                    end else if (!tx_busy) begin 
                        tx_busy_seen <= 1'b0; 
                        send_state <= SEND_IDLE; 
                    end 
                end
                default: send_state <= SEND_IDLE;
            endcase
        end
    end

    assign LED = {pitch_type, aim_x, aim_y, in_title_screen, game_over, pmod_valid, pmod_ack_in};
    handshake #(.WIDTH(6)) pitcher_handshake (
        .clk(clk), .rst(rst), .tx_start(tx_start), .tx_data(tx_data), .tx_busy(tx_busy),
        .pmod_valid(pmod_valid), .pmod_tx_data(pmod_tx_data), .pmod_ack_in(pmod_ack_in),
        .rx_start(fb_rx_start), .rx_data(fb_rx_data),
        .pmod_valid_in(pmod_fb_valid_in), .pmod_rx_data(pmod_fb_rx_data), .pmod_ack_out(pmod_fb_ack_out)
    );
endmodule

module pitcher_test (
    input logic clk, 
    input logic rst, 
    input logic tick_60hz,
    input logic up, 
    input logic down, 
    input logic left, 
    input logic right,
    input logic btn_confirm, 
    input logic btn_cancel, 
    input logic pitch_done, 
    input logic next_pitch_pulse,
    output logic [1:0] pitch_type, 
    output logic [4:0] aim_x, 
    output logic [4:0] aim_y,
    output logic pitch_start, 
    output logic [2:0] state_out, 
    output logic [15:0] LED
);
    localparam logic [2:0] STATE_TYPE=3'd0, STATE_AIM=3'd1, STATE_SEND=3'd2, STATE_WAIT=3'd3, STATE_CONFIRM=3'd4, STATE_WAIT_NEXT=3'd5;
    logic [2:0] state; 
    logic [2:0] aim_div;
    always_ff @(posedge clk) begin
        if (rst) begin 
            LED <= 16'd0; 
            state <= STATE_TYPE; 
            pitch_type <= 2'd0; 
            aim_x <= 5'd16; 
            aim_y <= 5'd16; 
            pitch_start <= 1'b0; 
            aim_div <= 3'd0; 
        end else begin
            pitch_start <= 1'b0;
            case (state)
                STATE_TYPE: begin
                    aim_div <= 3'd0;
                    if (up) begin 
                        pitch_type <= 2'd0; 
                        state <= STATE_CONFIRM; 
                    end else if (left) begin 
                        pitch_type <= 2'd1; 
                        state <= STATE_CONFIRM; 
                    end else if (down) begin 
                        pitch_type <= 2'd2; 
                        state <= STATE_CONFIRM; 
                    end else if (right) begin 
                        pitch_type <= 2'd3; 
                        state <= STATE_CONFIRM; 
                    end
                end
                STATE_CONFIRM: begin
                    if (btn_confirm) begin 
                        aim_x <= 5'd16; 
                        aim_y <= 5'd16; 
                        state <= STATE_AIM; 
                    end else if (btn_cancel) state <= STATE_TYPE;
                end
                STATE_AIM: begin
                    if (tick_60hz) begin
                        if (aim_div == 3'd5) begin
                            aim_div <= 3'd0;
                            if (up && aim_y > 5'd0) aim_y <= aim_y - 5'd1;
                            if (down && aim_y < 5'd31) aim_y <= aim_y + 5'd1;
                            if (left && aim_x > 5'd0) aim_x <= aim_x - 5'd1;
                            if (right && aim_x < 5'd31) aim_x <= aim_x + 5'd1;
                        end else aim_div <= aim_div + 3'd1;
                    end
                    if (btn_confirm) state <= STATE_SEND;
                end
                STATE_SEND: begin 
                    pitch_start <= 1'b1; 
                    state <= STATE_WAIT; 
                end
                STATE_WAIT: if (pitch_done) state <= STATE_WAIT_NEXT;
                STATE_WAIT_NEXT: if (next_pitch_pulse) state <= STATE_TYPE;
                default: state <= STATE_TYPE;
            endcase
        end
    end
    assign state_out = state;
endmodule

module trajectory_test (
    input logic clk, 
    input logic rst, 
    input logic frame_tick, 
    input logic pitch_start,
    input logic [1:0] pitch_type, 
    input logic [4:0] aim_x, 
    input logic [4:0] aim_y,
    output logic signed [10:0] ball_x, 
    output logic signed [10:0] ball_y, 
    output logic [5:0] ball_r,
    output logic pitch_active, 
    output logic pitch_done,
    output logic signed [10:0] trail_x [0:15], 
    output logic signed [10:0] trail_y [0:15], 
    output logic [15:0] trail_valid
);
    parameter integer PITCH_FRAMES = 64; 
    parameter signed [10:0] PITCH_START_X = 11'sd230, PITCH_START_Y = 11'sd145;
    localparam signed [10:0] ZONE_CX = 11'sd367, ZONE_CY = 11'sd250;
    logic [6:0] frame_cnt; 
    logic signed [10:0] target_x, target_y, break_x, break_y; 
    logic [1:0] cur_pitch_type;
    logic signed [23:0] split_drop; 
    logic signed [18:0] dx, dy;

    always_comb begin
        target_x = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
        target_y = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);
        split_drop = $signed({1'b0, frame_cnt}) * $signed({1'b0, frame_cnt}) * $signed(7'd64 - frame_cnt);
        case (cur_pitch_type)
            2'd1: begin 
                break_x = (split_drop >>> 10); 
                break_y = -(split_drop >>> 11); 
            end
            2'd2: begin 
                break_x = 11'sd0; 
                break_y = -(split_drop >>> 10); 
            end
            2'd3: begin 
                break_x = -(split_drop >>> 10); 
                break_y = -(split_drop >>> 11); 
            end
            default: begin 
                break_x = 11'sd0; 
                break_y = 11'sd0; 
            end
        endcase
        dx = ((target_x - PITCH_START_X) * $signed({1'b0, frame_cnt})) >>> 6;
        dy = ((target_y - PITCH_START_Y) * $signed({1'b0, frame_cnt})) >>> 6;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            frame_cnt <= 7'd0; 
            ball_x <= PITCH_START_X; 
            ball_y <= PITCH_START_Y; 
            ball_r <= 6'd12; 
            pitch_active <= 1'b0; 
            pitch_done <= 1'b0; 
            cur_pitch_type <= 2'd0; 
            trail_valid <= 16'd0;
            for (integer i = 0; i < 16; i = i + 1) begin 
                trail_x[i] <= 11'sd0; 
                trail_y[i] <= 11'sd0; 
            end
        end else begin
            pitch_done <= 1'b0;
            if (pitch_start && !pitch_active) begin
                pitch_active <= 1'b1; 
                frame_cnt <= 7'd1; 
                cur_pitch_type <= pitch_type; ball_x <= PITCH_START_X; 
                ball_y <= PITCH_START_Y; 
                ball_r <= 6'd12; 
                trail_valid <= 16'd0;
            end else if (pitch_active && frame_tick) begin
                if (frame_cnt < PITCH_FRAMES) begin
                    frame_cnt <= frame_cnt + 7'd1;
                    ball_x <= PITCH_START_X + dx[10:0] + break_x; 
                    ball_y <= PITCH_START_Y + dy[10:0] + break_y; 
                    ball_r <= 6'd12 - (frame_cnt >> 3);
                    if (frame_cnt >= 7'd4 && frame_cnt[1:0] == 2'd0) begin
                        trail_x[frame_cnt[5:2] - 4'd1] <= PITCH_START_X + dx[10:0] + break_x;
                        trail_y[frame_cnt[5:2] - 4'd1] <= PITCH_START_Y + dy[10:0] + break_y;
                        trail_valid[frame_cnt[5:2] - 4'd1] <= 1'b1;
                    end
                end else begin 
                    ball_x <= target_x; 
                    ball_y <= target_y; 
                    pitch_active <= 1'b0; 
                    pitch_done <= 1'b1; 
                end
            end
        end
    end
endmodule

module renderer (
    input logic clk_25m, 
    input logic rst, 
    input logic frame_tick, 
    input logic video_on,
    input logic [9:0] px, 
    input logic [9:0] py, 
    input logic [1:0] pitch_type,
    input logic [4:0] aim_x, 
    input logic [4:0] aim_y,
    input logic signed [10:0] ball_x, 
    input logic signed [10:0] ball_y, 
    input logic [5:0] ball_r,
    input logic pitch_active, 
    input logic [2:0] pitch_state,
    input logic signed [10:0] trail_x [0:15], 
    input logic signed [10:0] trail_y [0:15], 
    input logic [15:0] trail_valid,
    input logic [3:0] away_score, 
    input logic [3:0] home_score,
    input logic [1:0] balls, 
    input logic [1:0] strikes, 
    input logic [1:0] outs, 
    input logic [2:0] bases,
    input logic hit_anim_active, 
    input logic hit_result_show, 
    input logic hit_result_is_hit,
    input logic signed [10:0] hit_ball_x, 
    input logic signed [10:0] hit_ball_y, 
    input logic [5:0] hit_ball_r,
    input logic in_title_screen, 
    input logic game_over, 
    input logic [1:0] game_result,
    output logic [3:0] vgaRed, 
    output logic [3:0] vgaGreen, 
    output logic [3:0] vgaBlue
);
    localparam signed [10:0] ZONE_CX = 11'sd367, ZONE_CY = 11'sd250;
    localparam logic [9:0] CROSS_CX = 10'd320, CROSS_CY = 10'd62;

    logic [4:0] blink_cnt; 
    logic blink_on;
    always_ff @(posedge clk_25m) begin
        if (rst) blink_cnt <= 5'd0;
        else if (frame_tick) blink_cnt <= blink_cnt + 5'd1;
    end
    assign blink_on = blink_cnt[3];

    logic [18:0] background_addr; 
    logic [3:0] background_index; 
    logic [11:0] bg_rgb;
    assign background_addr = (py * 17'd640) + px;
    blk_mem_pitch_ui pitcher_background (.clka(clk_25m), .wea(1'b0), .addra(background_addr), .dina(4'd0), .douta(background_index));

    always_comb case (background_index)
        4'd0:bg_rgb=12'hEDD;
        4'd1:bg_rgb=12'h8A4;
        4'd2:bg_rgb=12'h693;
        4'd3:bg_rgb=12'hB74;
        4'd4:bg_rgb=12'h864;
        4'd5:bg_rgb=12'h753;
        4'd6:bg_rgb=12'h253;
        4'd7:bg_rgb=12'h244;
        4'd8:bg_rgb=12'h243;
        4'd9:bg_rgb=12'h242;
        4'd10:bg_rgb=12'h143;
        4'd11:bg_rgb=12'h322;
        4'd12:bg_rgb=12'h123;
        4'd13:bg_rgb=12'h112;
        4'd14:bg_rgb=12'h101;
        4'd15:bg_rgb=12'h120;
        default:bg_rgb=12'hEDD;
    endcase

    function automatic logic [4:0] font_row(input logic [7:0] ch, input logic [2:0] row);
        case (ch)
            "0":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10011;3:font_row=5'b10101;4:font_row=5'b11001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "1":case(row)0:font_row=5'b00100;1:font_row=5'b01100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "2":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b00001;3:font_row=5'b00110;4:font_row=5'b01000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "3":case(row)0:font_row=5'b11110;1:font_row=5'b00001;2:font_row=5'b00001;3:font_row=5'b01110;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "4":case(row)0:font_row=5'b00010;1:font_row=5'b00110;2:font_row=5'b01010;3:font_row=5'b10010;4:font_row=5'b11111;5:font_row=5'b00010;6:font_row=5'b00010;default:font_row=5'b00000;endcase
            "5":case(row)0:font_row=5'b11111;1:font_row=5'b10000;2:font_row=5'b11110;3:font_row=5'b00001;4:font_row=5'b00001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "6":case(row)0:font_row=5'b01110;1:font_row=5'b10000;2:font_row=5'b11110;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "7":case(row)0:font_row=5'b11111;1:font_row=5'b00001;2:font_row=5'b00010;3:font_row=5'b00100;4:font_row=5'b01000;5:font_row=5'b01000;6:font_row=5'b01000;default:font_row=5'b00000;endcase
            "8":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b01110;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "9":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b01111;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            ".":case(row)6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "A":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11111;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "B":case(row)0:font_row=5'b11110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11110;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "C":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10000;3:font_row=5'b10000;4:font_row=5'b10000;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "E":case(row)0:font_row=5'b11111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b11110;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "H":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11111;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "I":case(row)0:font_row=5'b01110;1:font_row=5'b00100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "K":case(row)0:font_row=5'b10001;1:font_row=5'b10010;2:font_row=5'b10100;3:font_row=5'b11000;4:font_row=5'b10100;5:font_row=5'b10010;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "L":case(row)0:font_row=5'b10000;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b10000;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "M":case(row)0:font_row=5'b10001;1:font_row=5'b11011;2:font_row=5'b10101;3:font_row=5'b10101;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "N":case(row)0:font_row=5'b10001;1:font_row=5'b11001;2:font_row=5'b10101;3:font_row=5'b10011;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "O":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "P":case(row)0:font_row=5'b11110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11110;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b10000;default:font_row=5'b00000;endcase
            "R":case(row)0:font_row=5'b11110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11110;4:font_row=5'b10100;5:font_row=5'b10010;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "S":case(row)0:font_row=5'b01111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b01110;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "T":case(row)0:font_row=5'b11111;1:font_row=5'b00100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "U":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "V":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b01010;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "W":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10101;4:font_row=5'b10101;5:font_row=5'b11011;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "Y":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b01010;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            default:font_row=5'b00000;
        endcase
    endfunction

    logic signed [10:0] px_s, py_s, aim_px, aim_py;
    assign px_s = $signed({1'b0, px}); assign py_s = $signed({1'b0, py});
    assign aim_px = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
    assign aim_py = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);

    logic signed [11:0] dx, dy, hdx, hdy, adx, ady;
    logic [11:0] abs_dx, abs_dy, abs_hdx, abs_hdy, abs_adx, abs_ady;
    logic in_ball, in_hit_ball, in_aim_circle, in_zone;

    assign dx = px_s - ball_x; 
    assign dy = py_s - ball_y;
    assign abs_dx = dx[11] ? -dx : dx; 
    assign abs_dy = dy[11] ? -dy : dy;
    assign in_ball = pitch_active && (abs_dx <= {6'd0, ball_r}) && (abs_dy <= {6'd0, ball_r}) &&
                     (({12'd0, abs_dx} * {12'd0, abs_dx}) + ({12'd0, abs_dy} * {12'd0, abs_dy}) <= ({18'd0, ball_r} * {18'd0, ball_r}));

    assign hdx = px_s - hit_ball_x; 
    assign hdy = py_s - hit_ball_y;
    assign abs_hdx = hdx[11] ? -hdx : hdx; 
    assign abs_hdy = hdy[11] ? -hdy : hdy;
    assign in_hit_ball = hit_anim_active && (abs_hdx <= {6'd0, hit_ball_r}) && (abs_hdy <= {6'd0, hit_ball_r}) &&
                         (({12'd0, abs_hdx} * {12'd0, abs_hdx}) + ({12'd0, abs_hdy} * {12'd0, abs_hdy}) <= ({18'd0, hit_ball_r} * {18'd0, hit_ball_r}));

    assign adx = px_s - aim_px; 
    assign ady = py_s - aim_py;
    assign abs_adx = adx[11] ? -adx : adx; 
    assign abs_ady = ady[11] ? -ady : ady;
    assign in_aim_circle = (pitch_state == 3'd1) && (abs_adx <= 12'd4) && (abs_ady <= 12'd4) &&
                           ((({12'd0, abs_adx} * {12'd0, abs_adx}) + ({12'd0, abs_ady} * {12'd0, abs_ady})) >= 24'd9) &&
                           ((({12'd0, abs_adx} * {12'd0, abs_adx}) + ({12'd0, abs_ady} * {12'd0, abs_ady})) <= 24'd16);

    assign in_zone = ((((px >= 10'd338 && px <= 10'd339) || (px >= 10'd395 && px <= 10'd396)) && (py >= 10'd220 && py <= 10'd280)) ||
                      (((py >= 10'd220 && py <= 10'd221) || (py >= 10'd279 && py <= 10'd280)) && (px >= 10'd338 && px <= 10'd396)));

    logic in_trail_dot;
    always_comb begin
        logic signed [11:0] tdx, tdy; 
        integer k; in_trail_dot = 1'b0;
        if (pitch_active) begin
            for (k = 0; k < 16; k = k + 1) begin 
                if (trail_valid[k]) begin
                    tdx = px_s - trail_x[k]; 
                    tdy = py_s - trail_y[k];
                end
            end
            if ((tdx >= -12'sd1 && tdx <= 12'sd1) && (tdy >= -12'sd1 && tdy <= 12'sd1)) in_trail_dot = 1'b1;
        end
    end

    logic in_title_text;
    always_comb begin
        logic [9:0] tx, ty; 
        logic [4:0] idx; 
        logic [2:0] col, row; 
        logic [7:0] ch; 
        logic [4:0] bits;
        in_title_text = 1'b0; ch = " ";
        if (in_title_screen && px >= 10'd104 && px < 10'd536 && py >= 10'd226 && py < 10'd254) begin
            tx = px - 10'd104; 
            ty = py - 10'd226; 
            idx = tx / 10'd24; 
            col = (tx % 10'd24) >> 2; 
            row = ty >> 2;
            if (col < 3'd5) begin
                case (idx)
                    0:ch="S";
                    1:ch="H";
                    2:ch="O";
                    3:ch="H";
                    4:ch="E";
                    5:ch="I";
                    6:ch=" ";
                    7:ch="V";
                    8:ch=".";
                    9:ch="S";
                    10:ch=".";
                    11:ch=" ";
                    12:ch="O";
                    13:ch="H";
                    14:ch="T";
                    15:ch="A";
                    16:ch="N";
                    17:ch="I";
                    default:ch=" ";
                endcase
                bits = font_row(ch, row); 
                if (bits[4 - col]) in_title_text = 1'b1;
            end
        end
    end

    logic in_ui_cross, in_ui_text, show_ui, show_up, show_down, show_left, show_right;
    assign show_ui = ((pitch_state == 3'd0) || (pitch_state == 3'd4)) && !game_over && !in_title_screen;
    assign show_up = show_ui && !((pitch_state == 3'd4) && (pitch_type == 2'd0) && !blink_on);
    assign show_left = show_ui && !((pitch_state == 3'd4) && (pitch_type == 2'd1) && !blink_on);
    assign show_down = show_ui && !((pitch_state == 3'd4) && (pitch_type == 2'd2) && !blink_on);
    assign show_right = show_ui && !((pitch_state == 3'd4) && (pitch_type == 2'd3) && !blink_on);

    always_comb begin
        logic signed [10:0] cdx, cdy; 
        logic [9:0] tx, ty; 
        logic [2:0] char_idx, col_idx, row_idx; 
        logic [7:0] ch; 
        logic [4:0] bits;
        logic arr_up, arr_down, arr_left, arr_right, arr_center, txt_up, txt_down, txt_left, txt_right;
        cdx = px_s - $signed({1'b0, CROSS_CX}); cdy = py_s - $signed({1'b0, CROSS_CY});
        arr_center = (cdx == 0) && (cdy == 0);
        arr_up = ((cdx == 0) && (cdy >= -11'sd16 && cdy < 0)) || ((cdy >= -11'sd22 && cdy <= -11'sd16) && (cdx >= -(cdy + 11'sd22)) && (cdx <= (cdy + 11'sd22)));
        arr_down = ((cdx == 0) && (cdy > 0 && cdy <= 11'sd16)) || ((cdy >= 11'sd16 && cdy <= 11'sd22) && (cdx >= -(11'sd22 - cdy)) && (cdx <= (11'sd22 - cdy)));
        arr_left = ((cdy == 0) && (cdx >= -11'sd16 && cdx < 0)) || ((cdx >= -11'sd22 && cdx <= -11'sd16) && (cdy >= -(cdx + 11'sd22)) && (cdy <= (cdx + 11'sd22)));
        arr_right = ((cdy == 0) && (cdx > 0 && cdx <= 11'sd16)) || ((cdx >= 11'sd16 && cdx <= 11'sd22) && (cdy >= -(11'sd22 - cdx)) && (cdy <= (11'sd22 - cdx)));
        in_ui_cross = (show_ui && arr_center) || (show_up && arr_up) || (show_down && arr_down) || (show_left && arr_left) || (show_right && arr_right);

        txt_up=0; txt_down=0; txt_left=0; txt_right=0; ch=8'h20;
        if (px>=10'd305&&px<10'd335&&py>=10'd30&&py<10'd37) begin 
            tx=px-10'd305; 
            ty=py-10'd30; 
            char_idx=tx/6; 
            col_idx=tx%6; 
            row_idx=ty[2:0]; 
            if(col_idx<5) begin 
                case(char_idx)
                    0:ch="4";
                    1:ch="S";
                    2:ch="E";
                    3:ch="A";
                    4:ch="M";
                    default:ch=" ";
                endcase
                bits=font_row(ch,row_idx);
                txt_up=bits[4-col_idx];
            end
        end
        else if (px>=10'd305&&px<10'd335&&py>=10'd88&&py<10'd95) begin
            tx=px-10'd305;
            ty=py-10'd88;
            char_idx=tx/6;
            col_idx=tx%6;
            row_idx=ty[2:0];
            if(col_idx<5) begin
                case(char_idx)
                    0:ch="S";
                    1:ch="P";
                    2:ch="L";
                    3:ch="I";
                    4:ch="T";
                    default:ch=" ";
                endcase
                bits=font_row(ch,row_idx);
                txt_down=bits[4-col_idx];
            end
        end
        else if (px>=10'd263&&px<10'd293&&py>=10'd59&&py<10'd66) begin
            tx=px-10'd263;
            ty=py-10'd59;
            char_idx=tx/6;
            col_idx=tx%6;
            row_idx=ty[2:0];
            if(col_idx<5) begin
                case(char_idx)
                    0:ch="C";
                    1:ch="U";
                    2:ch="R";
                    3:ch="V";
                    4:ch="E";
                    default:ch=" ";
                endcase
                bits=font_row(ch,row_idx);
                txt_left=bits[4-col_idx];
            end
        end
        else if (px>=10'd348&&px<10'd384&&py>=10'd59&&py<10'd66) begin
            tx=px-10'd348;
            ty=py-10'd59;
            char_idx=tx/6;
            col_idx=tx%6;
            row_idx=ty[2:0];
            if(col_idx<5) begin
                case(char_idx)
                    0:ch="S";
                    1:ch="I";
                    2:ch="N";
                    3:ch="K";
                    4:ch="E";
                    5:ch="R";
                    default:ch=" ";
                endcase
                bits=font_row(ch,row_idx);
                txt_right=bits[4-col_idx];
            end
        end
        in_ui_text = (show_up && txt_up) || (show_down && txt_down) || (show_left && txt_left) || (show_right && txt_right);
    end

    logic in_result_txt; 
    logic [11:0] result_txt_rgb;
    always_comb begin
        logic [2:0] r_idx, r_col, r_row; 
        logic [7:0] rch; 
        logic [4:0] rbits;
        in_result_txt = 1'b0; 
        result_txt_rgb = 12'h000;
        if (hit_result_show && !game_over && px>=10'd284&&px<10'd356&&py>=10'd105&&py<10'd133) begin
            r_idx=(px-10'd284)/10'd24; 
            r_col=((px-10'd284)%10'd24)>>2; 
            r_row=(py-10'd105)>>2;
            if (r_col<5) begin
                if (hit_result_is_hit) begin 
                    case(r_idx)
                        0:rch="H";
                        1:rch="I";
                        2:rch="T";
                        default:rch=" ";
                    endcase
                    result_txt_rgb=12'h0F0;
                end
                else begin
                    case(r_idx)
                        0:rch="O";
                        1:rch="U";
                        2:rch="T";
                        default:rch=" ";
                    endcase
                    result_txt_rgb=12'hF22;
                end
                rbits=font_row(rch,r_row);
                if(rbits[4-r_col])
                    in_result_txt=1'b1;
            end
        end
    end

    logic in_gameover_txt; 
    logic [11:0] gameover_rgb;
    always_comb begin
        logic [9:0] gx, gy; 
        logic [2:0] g_idx, g_col, g_row; 
        logic [7:0] gch; 
        logic [4:0] gbits;
        in_gameover_txt = 1'b0; 
        gameover_rgb = 12'h000; 
        gch = " ";
        if (game_over) begin
            if (game_result==2'd2 && px>=10'd224&&px<10'd416&&py>=10'd212&&py<10'd268) begin
                gx=px-10'd224; 
                gy=py-10'd212; 
                g_idx=gx/10'd48; 
                g_col=(gx%10'd48)>>3; 
                g_row=gy>>3;
                if (g_col<5) begin 
                    case(g_idx)
                        0:gch="L";
                        1:gch="O";
                        2:gch="S";
                        3:gch="E";
                        default:gch=" ";
                    endcase
                    gbits=font_row(gch,g_row);
                    if(gbits[4-g_col])
                        in_gameover_txt=1'b1;
                    gameover_rgb=12'hF22;
                end
            end
            else if ((game_result==2'd1||game_result==2'd3) && px>=10'd248&&px<10'd392&&py>=10'd212&&py<10'd268) begin
                gx=px-10'd248; gy=py-10'd212; g_idx=gx/10'd48; g_col=(gx%10'd48)>>3; g_row=gy>>3;
                if (g_col<5) begin
                    if (game_result==2'd1) begin
                        case(g_idx)
                            0:gch="W";
                            1:gch="I";
                            2:gch="N";
                            default:gch=" ";
                        endcase
                        gameover_rgb=12'h0F0;
                    end
                    else begin
                        case(g_idx)
                            0:gch="T";
                            1:gch="I";
                            2:gch="E";
                            default:gch=" ";
                        endcase
                        gameover_rgb=12'hFF0;
                    end
                    gbits=font_row(gch,g_row); if(gbits[4-g_col]) in_gameover_txt=1'b1;
                end
            end
        end
    end

    logic in_sb; 
    logic [11:0] sb_rgb;
    always_comb begin
        logic [9:0] sx, sy, tx, ty; 
        logic [2:0] char_idx, col_idx, row_idx; 
        logic [7:0] ch; 
        logic [4:0] bits; 
        logic signed [10:0] bdx, bdy, ldx, ldy;
        in_sb=0; 
        sb_rgb=0; 
        ch=8'h20;
        if (px>=10'd460&&px<10'd628&&py>=10'd400&&py<10'd470) begin
            in_sb=1; 
            sx=px-10'd460; 
            sy=py-10'd400; 
            sb_rgb=12'h123;
            if (sx==0||sx==167||sy==0||sy==69) sb_rgb=12'h89A;
            else if (sy==23||sy==46) sb_rgb=12'h567;
            else if (sy<23&&sx<116) begin
                if (sx<6) sb_rgb=12'h02B;
                else if (sx>=84) begin 
                    sb_rgb=12'hFFF; 
                    if(sx>=95&&sx<105&&sy>=5&&sy<19) begin 
                        col_idx=(sx-95)>>1; 
                        row_idx=(sy-5)>>1; 
                        ch=8'h30+{4'd0,away_score}; 
                        bits=font_row(ch,row_idx); 
                        if(bits[4-col_idx]) sb_rgb=12'h000; 
                    end 
                end else begin 
                    sb_rgb=12'h234; 
                    if(sx>=14&&sx<62&&sy>=5&&sy<19) begin 
                        tx=sx-14; ty=sy-5; 
                        char_idx=tx/12; 
                        col_idx=(tx%12)>>1; 
                        row_idx=ty>>1; 
                        if(col_idx<5) begin 
                            case(char_idx)
                                0:ch="A";
                                1:ch="W";
                                2:ch="A";
                                3:ch="Y";
                                default:ch=" ";
                            endcase 
                            bits=font_row(ch,row_idx); 
                            if(bits[4-col_idx]) sb_rgb=12'hFFF; 
                        end 
                    end 
                end
            end else if (sy>23&&sy<46&&sx<116) begin
                if (sx<6) sb_rgb=12'h06A;
                else if (sx>=84) begin 
                    sb_rgb=12'hFFF; 
                    if(sx>=95&&sx<105&&sy>=28&&sy<42) begin 
                        col_idx=(sx-95)>>1; 
                        row_idx=(sy-28)>>1; 
                        ch=8'h30+{4'd0,home_score}; 
                        bits=font_row(ch,row_idx); 
                        if(bits[4-col_idx]) sb_rgb=12'h000; 
                    end 
                end else begin 
                    sb_rgb=12'h234; 
                    if(sx>=14&&sx<62&&sy>=28&&sy<42) begin 
                        tx=sx-14; 
                        ty=sy-28; 
                        char_idx=tx/12; 
                        col_idx=(tx%12)>>1; 
                        row_idx=ty>>1; 
                        if(col_idx<5) begin 
                            case(char_idx)
                                0:ch="H";
                                1:ch="O";
                                2:ch="M";
                                3:ch="E";
                                default:ch=" ";
                            endcase 
                            bits=font_row(ch,row_idx); 
                            if(bits[4-col_idx]) sb_rgb=12'hFFF; 
                        end 
                    end 
                end
            end else if (sy<46&&sx>=116) begin
                sb_rgb=12'h112;
                bdx=$signed({1'b0,sx})-11'sd142; 
                bdy=$signed({1'b0,sy})-11'sd14; 
                if((bdx<0?-bdx:bdx)+(bdy<0?-bdy:bdy)<=8) sb_rgb=bases[1]?12'hF11:12'hFFF;
                bdx=$signed({1'b0,sx})-11'sd131; 
                bdy=$signed({1'b0,sy})-11'sd25; 
                if((bdx<0?-bdx:bdx)+(bdy<0?-bdy:bdy)<=8) sb_rgb=bases[2]?12'hF11:12'hFFF;
                bdx=$signed({1'b0,sx})-11'sd153; 
                bdy=$signed({1'b0,sy})-11'sd25; 
                if((bdx<0?-bdx:bdx)+(bdy<0?-bdy:bdy)<=8) sb_rgb=bases[0]?12'hF11:12'hFFF;
            end else if (sy>46) begin
                sb_rgb=12'h112;
                if(sx>=12&&sx<17&&sy>=54&&sy<61) begin 
                    bits=font_row("B",sy-54); 
                    if(bits[4-(sx-12)]) sb_rgb=12'hFFF; 
                end else if(sx>=70&&sx<75&&sy>=54&&sy<61) begin 
                    bits=font_row("S",sy-54); 
                    if(bits[4-(sx-70)]) sb_rgb=12'hFFF; 
                end else if(sx>=116&&sx<121&&sy>=54&&sy<61) begin 
                    bits=font_row("O",sy-54); 
                    if(bits[4-(sx-116)]) sb_rgb=12'hFFF; 
                end
                ldy=$signed({1'b0,sy})-11'sd57;
                if(ldy>=-4&&ldy<=4) begin
                    ldx=$signed({1'b0,sx})-11'sd28; 
                    if(ldx>=-4&&ldx<=4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(balls>=1)?12'h0E0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd40; 
                    if(ldx>=-4&&ldx<=4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(balls>=2)?12'h0E0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd52; 
                    if(ldx>=-4&&ldx<=4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(balls>=3)?12'h0E0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd86; 
                    if(ldx>=-4&&ldx<=4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(strikes>=1)?12'hFE0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd98; 
                    if(ldx>=-4&&ldx<=4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(strikes>=2)?12'hFE0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd132; 
                    if(ldx>=-4&&ldx<=4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(outs>=1)?12'hF11:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd144; 
                    if(ldx>=-4&&ldx<=4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(outs>=2)?12'hF11:12'hFFF;
                end
            end
        end
    end

    logic video_on_d, in_ball_d, in_hit_ball_d, in_trail_d, in_aim_d, in_zone_d, in_ui_cross_d, in_ui_text_d, in_result_txt_d, in_gameover_txt_d, in_title_text_d, in_title_screen_d, in_sb_d;
    logic [11:0] result_txt_rgb_d, gameover_rgb_d, sb_rgb_d;

    always_ff @(posedge clk_25m) begin
        video_on_d <= video_on; 
        in_ball_d <= in_ball; 
        in_hit_ball_d <= in_hit_ball; 
        in_trail_d <= in_trail_dot;
        in_aim_d <= in_aim_circle; 
        in_zone_d <= in_zone; 
        in_ui_cross_d <= in_ui_cross; 
        in_ui_text_d <= in_ui_text;
        in_result_txt_d <= in_result_txt; 
        result_txt_rgb_d <= result_txt_rgb;
        in_gameover_txt_d <= in_gameover_txt; 
        gameover_rgb_d <= gameover_rgb;
        in_title_text_d <= in_title_text; 
        in_title_screen_d <= in_title_screen; 
        in_sb_d <= in_sb; 
        sb_rgb_d <= sb_rgb;
    end

    always_comb begin
        if (!video_on_d) {vgaRed, vgaGreen, vgaBlue} = 12'h000;
        else if (game_over) {vgaRed, vgaGreen, vgaBlue} = in_gameover_txt_d ? gameover_rgb_d : 12'h000;
        else if (in_title_screen_d) {vgaRed, vgaGreen, vgaBlue} = in_title_text_d ? 12'hFFF : 12'h000;
        else if (in_sb_d) {vgaRed, vgaGreen, vgaBlue} = sb_rgb_d;
        else if (in_result_txt_d) {vgaRed, vgaGreen, vgaBlue} = result_txt_rgb_d;
        else if (in_hit_ball_d || in_ball_d) {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        else if (in_trail_d) {vgaRed, vgaGreen, vgaBlue} = 12'hF00;
        else if (in_ui_text_d || in_ui_cross_d) {vgaRed, vgaGreen, vgaBlue} = 12'hFF0;
        else if (in_aim_d) {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        else if (in_zone_d) {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        else {vgaRed, vgaGreen, vgaBlue} = bg_rgb;
    end
endmodule