module pitcher_top (
    input  logic       clk, 
    input  logic       rst, 
    // 按鈕
    input  logic       btnR, 
    input  logic       btnL,
    // 搖桿
    input  logic       JSTK_MISO, 
    output logic       JSTK_MOSI, 
    output logic       JSTK_SCLK, 
    output logic       JSTK_CS,
    // PMOD
    output logic       pmod_valid, 
    output logic [5:0] pmod_tx_data, 
    input  logic       pmod_ack_in,
    input  logic       pmod_valid_in, 
    input  logic [5:0] pmod_rx_data, 
    output logic       pmod_ack_out,
    output logic       hsync, 
    output logic       vsync,
    output logic [3:0] vgaRed, 
    output logic [3:0] vgaGreen, 
    output logic [3:0] vgaBlue
);  
    // 25 MHz clock 
    logic clk_25m;
    clock_divider #(.n(2)) clock_divider_25m (.clk(clk), .clk_div(clk_25m));

    //joystick
    logic [8:0] jstk_x;
    logic [7:0] jstk_y; 
    logic [9:0] jstk_x_axis; 
    logic [7:0] jstk_y_axis; 
    logic [7:0] jstk_btn;
    joystick u_joystick (.clk(clk), .reset(rst), .miso(JSTK_MISO), .mosi(JSTK_MOSI), .sclk(JSTK_SCLK), .cs(JSTK_CS), 
        .x_position(jstk_x), .y_position(jstk_y), .x_axis(jstk_x_axis), .y_axis(jstk_y_axis), .buttons(jstk_btn)
    );

    logic up_reg, down_reg, left_reg, right_reg, up, down, left, right;
    always_ff @(posedge clk_25m) begin
        if (rst) begin 
            up_reg    <= 0; 
            down_reg  <= 0; 
            left_reg  <= 0;  
            right_reg <= 0;
            up        <= 0; 
            down      <= 0; 
            left      <= 0; 
            right     <= 0; 
        end else begin
            up_reg    <= (jstk_y_axis < 8'd116); 
            down_reg  <= (jstk_y_axis > 8'd140); 
            left_reg  <= (jstk_x_axis > 10'd552); 
            right_reg <= (jstk_x_axis < 10'd472); 
            up        <= up_reg;
            down      <= down_reg;
            left      <= left_reg;
            right     <= right_reg;
        end
    end

    //buttons
    logic btnR_debounced, btnL_debounced, btnR_1pulse, btnL_1pulse;
    debounce debounce_btnR (.clk(clk_25m), .pb(btnR), .pb_debounced(btnR_debounced));
    debounce debounce_btnL (.clk(clk_25m), .pb(btnL), .pb_debounced(btnL_debounced));
    one_pulse onepulse_btnR (.clk(clk_25m), .pb_in(btnR_debounced), .pb_out(btnR_1pulse));
    one_pulse onepulse_btnL (.clk(clk_25m), .pb_in(btnL_debounced), .pb_out(btnL_1pulse));

    // VGA
    logic tick_60hz, vsync_delay, valid; 
    logic [9:0] h_cnt, v_cnt;
    vga_controller u_vga (.pclk(clk_25m), .reset(rst), .hsync(hsync), .vsync(vsync), .valid(valid), .h_cnt(h_cnt), .v_cnt(v_cnt));
    always_ff @(posedge clk_25m) begin
        if (rst) vsync_delay <= 1'b1;
        else vsync_delay <= vsync;
    end

    assign tick_60hz = vsync_delay && !vsync;

    // 封面與控制狀態
    logic in_title_screen, pitcher_ready, batter_ready, next_pitch_pulse, ready_tx_req;
    logic [1:0] pitch_type; 
    logic [4:0] aim_x, aim_y; 
    logic pitch_start, pitch_done; 
    logic [2:0] pitch_state; 
    logic game_over, game_over_pending; 
    logic [6:0] game_over_cnt; 
    logic [1:0] game_result;

    pitcher u_pitcher (
        .clk_25m(clk_25m), .rst(rst), .tick_60hz(tick_60hz), .up(up), .down(down), .left(left), .right(right),
        .btn_confirm(btnR_1pulse && !game_over && !game_over_pending && !in_title_screen),
        .btn_cancel(btnL_1pulse && !game_over && !game_over_pending && !in_title_screen),
        .pitch_done(pitch_done), .next_pitch_pulse(next_pitch_pulse),
        .pitch_type(pitch_type), .aim_x(aim_x), .aim_y(aim_y),
        .pitch_start(pitch_start), .state_out(pitch_state)
    );
    //trajectory
    logic signed [10:0] ball_x, ball_y;
    logic signed [10:0] trail_x [0:15], trail_y [0:15];
    logic [5:0] ball_r; 
    logic pitch_active; 
    logic [15:0] trail_valid;

    trajectory_pitcher u_traj (
        .clk_25m(clk_25m), .rst(rst), .tick_60hz(tick_60hz), .pitch_start(pitch_start), .pitch_type(pitch_type), .aim_x(aim_x), .aim_y(aim_y),
        .ball_x(ball_x), .ball_y(ball_y), .ball_r(ball_r), .pitch_active(pitch_active), .pitch_done(pitch_done), 
        .trail_x(trail_x), .trail_y(trail_y), .trail_valid(trail_valid)
    );

    // 記分板狀態與 6-bit 回傳解包
    logic [3:0] away_score, home_score; 
    logic [1:0] sb_balls, sb_strikes, sb_outs; 
    logic [2:0] sb_bases;
    logic rx_start; 
    logic [5:0] rx_data, data_clk; 
    logic rx_toggle, rx_reg1, rx_reg2, rx_reg3;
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
            data_clk <= 6'd0; 
            rx_toggle <= 1'b0; 
        end else if (rx_start) begin 
            data_clk <= rx_data; 
            rx_toggle <= ~rx_toggle; 
        end
    end

    always_ff @(posedge clk_25m) begin
        logic [3:0] next_away; 
        logic [1:0] next_outs; 
        logic [2:0] fb_dir; 
        logic [1:0] fb_type;
        if (rst) begin
            rx_reg1 <= 0; 
            rx_reg2 <= 0; 
            rx_reg3 <= 0;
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
            rx_reg1 <= rx_toggle; 
            rx_reg2 <= rx_reg1;
            rx_reg3 <= rx_reg2;
            next_pitch_pulse <= 1'b0; 
            ready_tx_req <= 1'b0;

            // 延遲約 2 秒 (120 幀) 後才跳進全黑結束畫面
            if (game_over_pending && !game_over && tick_60hz) begin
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
            if (hit_anim_active && tick_60hz) begin
                if (hit_anim_cnt < 7'd63) hit_anim_cnt <= hit_anim_cnt + 7'd1;
                else hit_anim_active <= 1'b0;
            end

            if (rx_reg2 != rx_reg3) begin
                rx_reg3 <= rx_reg2;
                if (data_clk == 6'd4) batter_ready <= 1'b1;
                else if (data_clk == 6'd3) next_pitch_pulse <= 1'b1;
                else if (!game_over && !game_over_pending) begin
                    next_away = away_score; 
                    next_outs = sb_outs;
                    if (data_clk[5]) begin
                        fb_type         = data_clk[4:3]; 
                        fb_dir          = data_clk[2:0];
                        hit_anim_active <= 1'b1; 
                        hit_anim_cnt    <= 7'd0; 
                        hit_anim_dir    <= fb_dir; 
                        hit_anim_type   <= fb_type;
                        hit_result_show <= 1'b1; 
                        sb_balls        <= 2'd0; 
                        sb_strikes      <= 2'd0;
                        if (fb_dir == 3'd1 || fb_dir == 3'd2 || fb_dir == 3'd3) begin
                            hit_result_is_hit <= 1'b1;
                            if (sb_bases[2]) begin 
                                next_away  = away_score + 4'd1; 
                                away_score <= next_away; 
                            end
                            sb_bases <= {sb_bases[1:0], 1'b1};
                        end else begin
                            hit_result_is_hit <= 1'b0;
                            if (sb_outs == 2'd2) begin 
                                next_outs = 2'd3; 
                                sb_outs   <= 2'd3; 
                            end else begin 
                                next_outs = sb_outs + 2'd1; 
                                sb_outs <= next_outs; 
                            end
                        end
                    end else if (data_clk == 6'd1) begin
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
                    end else if (data_clk == 6'd2) begin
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
                        end 
                        else sb_balls <= sb_balls + 2'd1;
                    end
                    if (next_away > home_score) begin
                        game_over_pending <= 1'b1; game_over_cnt <= 7'd0; game_result <= 2'd2;
                    end else if (next_outs == 2'd3) begin
                        game_over_pending <= 1'b1; game_over_cnt <= 7'd0; game_result <= (next_away == home_score) ? 2'd3 : 2'd1;
                    end
                end
            end
        end
    end

    renderer_pitcher u_render (
        .clk_25m(clk_25m), .rst(rst), .tick_60hz(tick_60hz), .valid(valid), .h_cnt(h_cnt), .v_cnt(v_cnt),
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

    logic pitch_start_100m, ready_tx_100m;
    assign pitch_start_100m = pitch_start_r2 && !pitch_start_r3;
    assign ready_tx_100m = ready_r2 && !ready_r3;

    typedef enum logic [2:0] { 
        SEND_IDLE, 
        SEND_TYPE,
        SEND_AIM_X, 
        SEND_AIM_Y, 
        SEND_READY 
    } send_state_t;

    send_state_t send_state; 
    logic tx_start, tx_busy, tx_busy_seen; 
    logic [5:0] tx_data;
    logic [4:0] latched_x, latched_y; 
    logic [1:0] latched_type;

    always_ff @(posedge clk) begin
        if (rst) begin 
            send_state   <= SEND_IDLE; 
            tx_start     <= 0; 
            tx_data      <= 0; 
            tx_busy_seen <= 0; 
            latched_type <= 0; 
            latched_x    <= 5'd16; 
            latched_y    <= 5'd16; 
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
                            tx_data  <= 6'd31; 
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
                            tx_data <= {4'd0, latched_type}; 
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
                            tx_data <= {1'd0, latched_x}; 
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
                            tx_data <= {1'd0, latched_y}; 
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

    handshake #(.WIDTH(6)) pitcher_handshake (
        .clk(clk), .rst(rst), .tx_start(tx_start), .tx_data(tx_data), .tx_busy(tx_busy),
        .pmod_valid(pmod_valid), .pmod_tx_data(pmod_tx_data), .pmod_ack_in(pmod_ack_in),
        .rx_start(rx_start), .rx_data(rx_data),
        .pmod_valid_in(pmod_valid_in), .pmod_rx_data(pmod_rx_data), .pmod_ack_out(pmod_ack_out)
    );
endmodule