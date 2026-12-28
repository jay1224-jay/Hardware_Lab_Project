module top_pitch_vga (
    input  logic        clk,        // 100MHz
    input  logic        rst,        // Reset
    // button
    input  logic        btnR,       // 確定球路 & 確定投球位置
    input  logic        btnL,       // 取消重選
    // joystick
    input  logic        JSTK_MISO,
    output logic        JSTK_MOSI,
    output logic        JSTK_SCLK,
    output logic        JSTK_CS,
    // handshake：送給打者端
    output logic        pmod_valid,
    output logic [4:0]  pmod_tx_data,
    input  logic        pmod_ack_in,
    // handshake：接收打者端回傳結果
    input  logic        pmod_fb_valid_in,
    input  logic [1:0]  pmod_fb_rx_data,
    output logic        pmod_fb_ack_out,
    // vga
    output logic        hsync,
    output logic        vsync,
    output logic [3:0]  vgaRed,
    output logic [3:0]  vgaGreen,
    output logic [3:0]  vgaBlue,
    // debug
    output logic [15:0] LED
);
    // 1. 除頻 100MHz -> 25MHz
    logic clk_25m;
    clock_divider #(.n(2)) clock_divider_25m (
        .clk(clk),
        .clk_div(clk_25m)
    );

    // 2. 搖桿 (100MHz)
    logic [8:0] jstk_x;
    logic [7:0] jstk_y;
    logic [9:0] jstk_x_axis;
    logic [7:0] jstk_y_axis;
    logic [7:0] jstk_btn;

    joystick u_joystick (
        .clk        (clk),
        .reset      (rst),
        .miso       (JSTK_MISO),
        .mosi       (JSTK_MOSI),
        .sclk       (JSTK_SCLK),
        .cs         (JSTK_CS),
        .x_position (jstk_x),
        .y_position (jstk_y),
        .x_axis     (jstk_x_axis),
        .y_axis     (jstk_y_axis),
        .buttons    (jstk_btn)
    );

    logic up_done, down_done, left_done, right_done;
    assign up_done    = (jstk_y_axis < 8'd116);
    assign down_done  = (jstk_y_axis > 8'd140);
    assign left_done  = (jstk_x_axis > 10'd552);
    assign right_done = (jstk_x_axis < 10'd472);

    logic up_reg, down_reg, left_reg, right_reg;
    logic up, down, left, right;
    always_ff @(posedge clk_25m) begin
        if (rst) begin
            up_reg    <= 1'b0; up    <= 1'b0;
            down_reg  <= 1'b0; down  <= 1'b0;
            left_reg  <= 1'b0; left  <= 1'b0;
            right_reg <= 1'b0; right <= 1'b0;
        end else begin
            up_reg    <= up_done;    up    <= up_reg;
            down_reg  <= down_done;  down  <= down_reg;
            left_reg  <= left_done;  left  <= left_reg;
            right_reg <= right_done; right <= right_reg;
        end
    end

    // button debounce and onepulse（統一在 25MHz）
    logic btnR_debounced, btnL_debounced, btnR_1pulse, btnL_1pulse;
    debounce debounce_btnR (.clk(clk_25m), .pb(btnR), .pb_debounced(btnR_debounced));
    debounce debounce_btnL (.clk(clk_25m), .pb(btnL), .pb_debounced(btnL_debounced));
    one_pulse onepulse_btnR (.clk(clk_25m), .pb_in(btnR_debounced), .pb_out(btnR_1pulse));
    one_pulse onepulse_btnL (.clk(clk_25m), .pb_in(btnL_debounced), .pb_out(btnL_1pulse));

    // 3. VGA 時序控制
    logic frame_tick, vsync_delay, valid;
    logic [9:0] h_cnt, v_cnt;

    vga_controller u_vga (
        .pclk  (clk_25m),
        .reset (rst),
        .hsync (hsync),
        .vsync (vsync),
        .valid (valid),
        .h_cnt (h_cnt),
        .v_cnt (v_cnt)
    );

    always_ff @(posedge clk_25m) begin
        if (rst)
            vsync_delay <= 1'b1;
        else
            vsync_delay <= vsync;
    end

    assign frame_tick = vsync_delay && !vsync;

    // 4. 投手狀態機
    logic [1:0] pitch_type;
    logic [4:0] aim_x, aim_y;
    logic       pitch_start, pitch_done;
    logic [2:0] pitch_state;
    logic [15:0] pitcher_led;

    pitcher_test u_pitcher (
        .clk         (clk_25m),
        .rst         (rst),
        .tick_60hz   (frame_tick),
        .up          (up),
        .down        (down),
        .left        (left),
        .right       (right),
        .btn_confirm (btnR_1pulse),
        .btn_cancel  (btnL_1pulse),
        .pitch_done  (pitch_done),
        .pitch_type  (pitch_type),
        .aim_x       (aim_x),
        .aim_y       (aim_y),
        .pitch_start (pitch_start),
        .state_out   (pitch_state),
        .LED         (pitcher_led)
    );

    // 5. 軌跡計算
    logic signed [10:0] ball_x, ball_y;
    logic [5:0]         ball_r;
    logic               pitch_active;
    logic signed [10:0] trail_x [0:15];
    logic signed [10:0] trail_y [0:15];
    logic [15:0]        trail_valid;

    trajectory_test u_traj (
        .clk          (clk_25m),
        .rst          (rst),
        .frame_tick   (frame_tick),
        .pitch_start  (pitch_start),
        .pitch_type   (pitch_type),
        .aim_x        (aim_x),
        .aim_y        (aim_y),
        .ball_x       (ball_x),
        .ball_y       (ball_y),
        .ball_r       (ball_r),
        .pitch_active (pitch_active),
        .pitch_done   (pitch_done),
        .trail_x      (trail_x),
        .trail_y      (trail_y),
        .trail_valid  (trail_valid)
    );

    // 6. 記分板狀態與打擊結果/飛球動畫
    logic [3:0] away_score;
    logic [3:0] home_score;
    logic [1:0] sb_balls;
    logic [1:0] sb_strikes;
    logic [1:0] sb_outs;
    logic [2:0] sb_bases;

    logic       fb_rx_start;
    logic [5:0] fb_rx_data;
    logic [1:0] fb_data_clk;
    logic       fb_rx_toggle;
    logic       fb_rx_meta, fb_rx_sync, fb_rx_seen;

    logic       hit_anim_active;
    logic       hit_result_show;
    logic       hit_result_is_hit; // 1: HIT, 0: OUT
    logic [6:0] hit_anim_cnt;
    logic signed [10:0] hit_ball_x, hit_ball_y;
    logic [5:0]         hit_ball_r;

    always_comb begin
        hit_ball_x = 11'sd367;
        hit_ball_y = 11'sd250 - $signed({4'd0, hit_anim_cnt} << 2);
        hit_ball_r = 6'd8 + (hit_anim_cnt >> 3);
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            fb_data_clk  <= 2'd0;
            fb_rx_toggle <= 1'b0;
        end else if (fb_rx_start) begin
            fb_data_clk  <= fb_rx_data[1:0];
            fb_rx_toggle <= ~fb_rx_toggle;
        end
    end

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            fb_rx_meta        <= 1'b0;
            fb_rx_sync        <= 1'b0;
            fb_rx_seen        <= 1'b0;
            away_score        <= 4'd0;
            home_score        <= 4'd0;
            sb_balls          <= 2'd0;
            sb_strikes        <= 2'd0;
            sb_outs           <= 2'd2;   // 2 人出局
            sb_bases          <= 3'b111; // 滿壘
            hit_anim_active   <= 1'b0;
            hit_result_show   <= 1'b0;
            hit_result_is_hit <= 1'b0;
            hit_anim_cnt      <= 7'd0;
        end else begin
            fb_rx_meta <= fb_rx_toggle;
            fb_rx_sync <= fb_rx_meta;

            if (pitch_start) begin
                hit_result_show <= 1'b0;
                hit_anim_active <= 1'b0;
            end

            if (hit_anim_active && frame_tick) begin
                if (hit_anim_cnt < 7'd63)
                    hit_anim_cnt <= hit_anim_cnt + 7'd1;
                else
                    hit_anim_active <= 1'b0;
            end

            if (fb_rx_sync != fb_rx_seen) begin
                fb_rx_seen <= fb_rx_sync;
                case (fb_data_clk)
                    2'd1: begin // 好球
                        if (sb_strikes == 2'd2) begin
                            sb_strikes        <= 2'd0;
                            sb_balls          <= 2'd0;
                            sb_outs           <= 2'd2;
                            sb_bases          <= 3'b111;
                            hit_result_show   <= 1'b1;
                            hit_result_is_hit <= 1'b0; // OUT
                        end else begin
                            sb_strikes <= sb_strikes + 2'd1;
                        end
                    end
                    2'd2: begin // 壞球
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
                    2'd3: begin // 打中
                        sb_balls          <= 2'd0;
                        sb_strikes        <= 2'd0;
                        hit_anim_active   <= 1'b1;
                        hit_anim_cnt      <= 7'd0;
                        hit_result_show   <= 1'b1;
                        hit_result_is_hit <= 1'b1; // HIT
                    end
                    default: ;
                endcase
            end
        end
    end

    renderer u_render (
        .clk_25m           (clk_25m),
        .rst               (rst),
        .frame_tick        (frame_tick),
        .video_on          (valid),
        .px                (h_cnt),
        .py                (v_cnt),
        .pitch_type        (pitch_type),
        .aim_x             (aim_x),
        .aim_y             (aim_y),
        .ball_x            (ball_x),
        .ball_y            (ball_y),
        .ball_r            (ball_r),
        .pitch_active      (pitch_active),
        .pitch_state       (pitch_state),
        .trail_x           (trail_x),
        .trail_y           (trail_y),
        .trail_valid       (trail_valid),
        .away_score        (away_score),
        .home_score        (home_score),
        .balls             (sb_balls),
        .strikes           (sb_strikes),
        .outs              (sb_outs),
        .bases             (sb_bases),
        .hit_anim_active   (hit_anim_active),
        .hit_result_show   (hit_result_show),
        .hit_result_is_hit (hit_result_is_hit),
        .hit_ball_x        (hit_ball_x),
        .hit_ball_y        (hit_ball_y),
        .hit_ball_r        (hit_ball_r),
        .vgaRed            (vgaRed),
        .vgaGreen          (vgaGreen),
        .vgaBlue           (vgaBlue)
    );

    // pitch_start (25MHz -> 100MHz)
    logic pitch_start_reg1, pitch_start_reg2, pitch_start_reg3, pitch_start_100m;
    always_ff @(posedge clk) begin
        if (rst) begin
            pitch_start_reg1 <= 1'b0;
            pitch_start_reg2 <= 1'b0;
            pitch_start_reg3 <= 1'b0;
        end else begin
            pitch_start_reg1 <= pitch_start;
            pitch_start_reg2 <= pitch_start_reg1;
            pitch_start_reg3 <= pitch_start_reg2;
        end
    end
    assign pitch_start_100m = pitch_start_reg2 && !pitch_start_reg3;

    typedef enum logic [1:0] {
        SEND_IDLE  = 2'd0,
        SEND_TYPE  = 2'd1,
        SEND_AIM_X = 2'd2,
        SEND_AIM_Y = 2'd3
    } send_state_t;

    send_state_t send_state;
    logic        tx_start;
    logic [4:0]  tx_data;
    logic        tx_busy;
    logic        tx_busy_seen;

    logic [1:0]  latched_type;
    logic [4:0]  latched_x, latched_y;
    logic [2:0]  tx_done_led;

    always_ff @(posedge clk) begin
        if (rst) begin
            send_state   <= SEND_IDLE;
            tx_start     <= 1'b0;
            tx_data      <= 5'd0;
            tx_busy_seen <= 1'b0;
            tx_done_led  <= 3'b000;
            latched_type <= 2'd0;
            latched_x    <= 5'd16;
            latched_y    <= 5'd16;
        end else begin
            tx_start <= 1'b0;

            case (send_state)
                SEND_IDLE: begin
                    tx_busy_seen <= 1'b0;
                    if (pitch_start_100m) begin
                        latched_type <= pitch_type;
                        latched_x    <= aim_x;
                        latched_y    <= aim_y;
                        tx_done_led  <= 3'b000;
                        send_state   <= SEND_TYPE;
                    end
                end

                SEND_TYPE: begin
                    if (!tx_busy_seen) begin
                        if (!tx_busy) begin
                            tx_data  <= {3'd0, latched_type};
                            tx_start <= 1'b1;
                        end else begin
                            tx_busy_seen <= 1'b1;
                        end
                    end else if (!tx_busy) begin
                        tx_busy_seen   <= 1'b0;
                        tx_done_led[0] <= 1'b1;
                        send_state     <= SEND_AIM_X;
                    end
                end

                SEND_AIM_X: begin
                    if (!tx_busy_seen) begin
                        if (!tx_busy) begin
                            tx_data  <= latched_x;
                            tx_start <= 1'b1;
                        end else begin
                            tx_busy_seen <= 1'b1;
                        end
                    end else if (!tx_busy) begin
                        tx_busy_seen   <= 1'b0;
                        tx_done_led[1] <= 1'b1;
                        send_state     <= SEND_AIM_Y;
                    end
                end

                SEND_AIM_Y: begin
                    if (!tx_busy_seen) begin
                        if (!tx_busy) begin
                            tx_data  <= latched_y;
                            tx_start <= 1'b1;
                        end else begin
                            tx_busy_seen <= 1'b1;
                        end
                    end else if (!tx_busy) begin
                        tx_busy_seen   <= 1'b0;
                        tx_done_led[2] <= 1'b1;
                        send_state     <= SEND_IDLE;
                    end
                end
            endcase
        end
    end

    logic       is_locked;
    logic [1:0] disp_type;
    logic [4:0] disp_x, disp_y;

    assign is_locked = (pitch_state == 3'd2) || (pitch_state == 3'd3);
    assign disp_type = is_locked ? latched_type : pitch_type;
    assign disp_x    = is_locked ? latched_x    : aim_x;
    assign disp_y    = is_locked ? latched_y    : aim_y;

    assign LED = {
        disp_type,
        disp_x,
        disp_y,
        (send_state != SEND_IDLE),
        tx_busy,
        pmod_valid,
        pmod_ack_in
    };

    handshake #(
        .WIDTH(6)
    ) pitcher_handshake (
        .clk           (clk),
        .rst           (rst),
        .tx_start      (tx_start),
        .tx_data       (tx_data),
        .tx_busy       (tx_busy),
        .pmod_valid    (pmod_valid),
        .pmod_tx_data  (pmod_tx_data),
        .pmod_ack_in   (pmod_ack_in),
        .rx_start      (fb_rx_start),
        .rx_data       (fb_rx_data),
        .pmod_valid_in (pmod_fb_valid_in),
        .pmod_rx_data  ({4'd0, pmod_fb_rx_data}),
        .pmod_ack_out  (pmod_fb_ack_out)
    );

endmodule

module pitcher_test (
    input  logic        clk,
    input  logic        rst,
    input  logic        tick_60hz,

    input  logic        up,
    input  logic        down,
    input  logic        left,
    input  logic        right,
    input  logic        btn_confirm,
    input  logic        btn_cancel,

    input  logic        pitch_done,

    output logic [1:0]  pitch_type,
    output logic [4:0]  aim_x,
    output logic [4:0]  aim_y,
    output logic        pitch_start,
    output logic [2:0]  state_out,
    output logic [15:0] LED
);
    localparam logic [2:0] STATE_TYPE    = 3'd0;
    localparam logic [2:0] STATE_AIM     = 3'd1;
    localparam logic [2:0] STATE_SEND    = 3'd2;
    localparam logic [2:0] STATE_WAIT    = 3'd3;
    localparam logic [2:0] STATE_CONFIRM = 3'd4;

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1;
    localparam logic [1:0] PITCH_SPLIT  = 2'd2;
    localparam logic [1:0] PITCH_SINKER = 2'd3;

    logic [2:0] state;
    logic       done_seen;
    logic [2:0] aim_div;

    always_ff @(posedge clk) begin
        if (rst) begin
            LED         <= 16'd0;
            state       <= STATE_TYPE;
            pitch_type  <= PITCH_4SEAM;
            aim_x       <= 5'd16;
            aim_y       <= 5'd16;
            pitch_start <= 1'b0;
            done_seen   <= 1'b0;
            aim_div     <= 3'd0;
        end else begin
            pitch_start <= 1'b0;

            case (state)
                STATE_TYPE: begin
                    done_seen <= 1'b0;
                    aim_div   <= 3'd0;

                    if (up) begin
                        pitch_type <= PITCH_4SEAM;
                        state      <= STATE_CONFIRM;
                    end else if (left) begin
                        pitch_type <= PITCH_CURVE;
                        state      <= STATE_CONFIRM;
                    end else if (down) begin
                        pitch_type <= PITCH_SPLIT;
                        state      <= STATE_CONFIRM;
                    end else if (right) begin
                        pitch_type <= PITCH_SINKER;
                        state      <= STATE_CONFIRM;
                    end
                end

                STATE_CONFIRM: begin
                    if (btn_confirm) begin
                        aim_x <= 5'd16;
                        aim_y <= 5'd16;
                        state <= STATE_AIM;
                    end else if (btn_cancel) begin
                        state <= STATE_TYPE;
                    end
                end

                STATE_AIM: begin
                    if (tick_60hz) begin
                        if (aim_div == 3'd5) begin
                            aim_div <= 3'd0;
                            if (up    && aim_y > 5'd0)  aim_y <= aim_y - 5'd1;
                            if (down  && aim_y < 5'd31) aim_y <= aim_y + 5'd1;
                            if (left  && aim_x > 5'd0)  aim_x <= aim_x - 5'd1;
                            if (right && aim_x < 5'd31) aim_x <= aim_x + 5'd1;
                        end else begin
                            aim_div <= aim_div + 3'd1;
                        end
                    end

                    if (btn_confirm) begin
                        state <= STATE_SEND;
                    end
                end

                STATE_SEND: begin
                    pitch_start <= 1'b1;
                    done_seen   <= 1'b0;
                    state       <= STATE_WAIT;
                end

                STATE_WAIT: begin
                    if (pitch_done) begin
                        done_seen <= 1'b1;
                    end
                    if (done_seen || pitch_done) begin
                        done_seen <= 1'b0;
                        state     <= STATE_TYPE;
                    end
                end

                default: state <= STATE_TYPE;
            endcase
        end
    end

    assign state_out = state;
endmodule

module trajectory_test (
    input  logic               clk,
    input  logic               rst,
    input  logic               frame_tick,
    input  logic               pitch_start,

    input  logic [1:0]         pitch_type,
    input  logic [4:0]         aim_x,
    input  logic [4:0]         aim_y,

    output logic signed [10:0] ball_x,
    output logic signed [10:0] ball_y,
    output logic [5:0]         ball_r,
    output logic               pitch_active,
    output logic               pitch_done,

    output logic signed [10:0] trail_x [0:15],
    output logic signed [10:0] trail_y [0:15],
    output logic [15:0]        trail_valid
);
    parameter integer PITCH_FRAMES = 64;
    parameter signed [10:0] PITCH_START_X = 11'sd230;
    parameter signed [10:0] PITCH_START_Y = 11'sd145;

    localparam signed [10:0] ZONE_CX = 11'sd367;
    localparam signed [10:0] ZONE_CY = 11'sd250;

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1;
    localparam logic [1:0] PITCH_SPLIT  = 2'd2;
    localparam logic [1:0] PITCH_SINKER = 2'd3;

    logic [6:0]         frame_cnt;
    logic signed [10:0] target_x, target_y;
    logic [1:0]         cur_pitch_type;

    logic signed [10:0] break_x, break_y;
    logic signed [23:0] split_drop;
    logic signed [18:0] dx, dy;

    always_comb begin
        target_x = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
        target_y = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);

        split_drop = $signed({1'b0, frame_cnt}) * $signed({1'b0, frame_cnt}) * $signed(7'd64 - frame_cnt);

        break_x = 11'sd0;
        break_y = 11'sd0;
        case (cur_pitch_type)
            PITCH_4SEAM: begin
                break_x = 11'sd0;
                break_y = 11'sd0;
            end
            PITCH_CURVE: begin
                break_x =  (split_drop >>> 10);
                break_y = -(split_drop >>> 11);
            end
            PITCH_SPLIT: begin
                break_x = 11'sd0;
                break_y = -(split_drop >>> 10);
            end
            PITCH_SINKER: begin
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
            frame_cnt      <= 7'd0;
            ball_x         <= PITCH_START_X;
            ball_y         <= PITCH_START_Y;
            ball_r         <= 6'd12;
            pitch_active   <= 1'b0;
            pitch_done     <= 1'b0;
            cur_pitch_type <= PITCH_4SEAM;
            trail_valid    <= 16'd0;
            for (integer i = 0; i < 16; i = i + 1) begin
                trail_x[i] <= 11'sd0;
                trail_y[i] <= 11'sd0;
            end
        end else begin
            pitch_done <= 1'b0;

            if (pitch_start && !pitch_active) begin
                pitch_active   <= 1'b1;
                frame_cnt      <= 7'd1;
                cur_pitch_type <= pitch_type;
                ball_x         <= PITCH_START_X;
                ball_y         <= PITCH_START_Y;
                ball_r         <= 6'd12;
                trail_valid    <= 16'd0;
            end else if (pitch_active && frame_tick) begin
                if (frame_cnt < PITCH_FRAMES) begin
                    frame_cnt <= frame_cnt + 7'd1;
                    ball_x    <= PITCH_START_X + dx[10:0] + break_x;
                    ball_y    <= PITCH_START_Y + dy[10:0] + break_y;
                    ball_r    <= 6'd12 - (frame_cnt >> 3);

                    if (frame_cnt >= 7'd4 && frame_cnt[1:0] == 2'd0) begin
                        trail_x[frame_cnt[5:2] - 4'd1]     <= PITCH_START_X + dx[10:0] + break_x;
                        trail_y[frame_cnt[5:2] - 4'd1]     <= PITCH_START_Y + dy[10:0] + break_y;
                        trail_valid[frame_cnt[5:2] - 4'd1] <= 1'b1;
                    end
                end else begin
                    ball_x       <= target_x;
                    ball_y       <= target_y;
                    pitch_active <= 1'b0;
                    pitch_done   <= 1'b1;
                end
            end
        end
    end
endmodule

module renderer (
    input  logic               clk_25m,
    input  logic               rst,
    input  logic               frame_tick,
    input  logic               video_on,
    input  logic [9:0]         px,
    input  logic [9:0]         py,
    input  logic [1:0]         pitch_type,
    input  logic [4:0]         aim_x,
    input  logic [4:0]         aim_y,
    input  logic signed [10:0] ball_x,
    input  logic signed [10:0] ball_y,
    input  logic [5:0]         ball_r,
    input  logic               pitch_active,
    input  logic [2:0]         pitch_state,
    input  logic signed [10:0] trail_x [0:15],
    input  logic signed [10:0] trail_y [0:15],
    input  logic [15:0]        trail_valid,

    input  logic [3:0]         away_score,
    input  logic [3:0]         home_score,
    input  logic [1:0]         balls,
    input  logic [1:0]         strikes,
    input  logic [1:0]         outs,
    input  logic [2:0]         bases,

    input  logic               hit_anim_active,
    input  logic               hit_result_show,
    input  logic               hit_result_is_hit,
    input  logic signed [10:0] hit_ball_x,
    input  logic signed [10:0] hit_ball_y,
    input  logic [5:0]         hit_ball_r,

    output logic [3:0]         vgaRed,
    output logic [3:0]         vgaGreen,
    output logic [3:0]         vgaBlue
);
    localparam signed [10:0] ZONE_CX = 11'sd367;
    localparam signed [10:0] ZONE_CY = 11'sd250;

    localparam logic [2:0] STATE_TYPE    = 3'd0;
    localparam logic [2:0] STATE_AIM     = 3'd1;
    localparam logic [2:0] STATE_CONFIRM = 3'd4;

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1;
    localparam logic [1:0] PITCH_SPLIT  = 2'd2;
    localparam logic [1:0] PITCH_SINKER = 2'd3;

    localparam logic [9:0] CROSS_CX = 10'd320;
    localparam logic [9:0] CROSS_CY = 10'd62;

    logic [4:0] blink_cnt;
    logic       blink_on;
    always_ff @(posedge clk_25m) begin
        if (rst)
            blink_cnt <= 5'd0;
        else if (frame_tick)
            blink_cnt <= blink_cnt + 5'd1;
    end
    assign blink_on = blink_cnt[3];

    logic [18:0] background_addr;
    logic [3:0]  background_index;
    logic [11:0] bg_rgb;

    assign background_addr = (py * 17'd640) + px;

    blk_mem_pitch_ui pitcher_background (
        .clka  (clk_25m),
        .wea   (1'b0),
        .addra (background_addr),
        .dina  (4'd0),
        .douta (background_index)
    );

    always_comb begin
        case (background_index)
            4'd0:    bg_rgb = 12'hEDD;
            4'd1:    bg_rgb = 12'h8A4;
            4'd2:    bg_rgb = 12'h693;
            4'd3:    bg_rgb = 12'hB74;
            4'd4:    bg_rgb = 12'h864;
            4'd5:    bg_rgb = 12'h753;
            4'd6:    bg_rgb = 12'h253;
            4'd7:    bg_rgb = 12'h244;
            4'd8:    bg_rgb = 12'h243;
            4'd9:    bg_rgb = 12'h242;
            4'd10:   bg_rgb = 12'h143;
            4'd11:   bg_rgb = 12'h322;
            4'd12:   bg_rgb = 12'h123;
            4'd13:   bg_rgb = 12'h112;
            4'd14:   bg_rgb = 12'h101;
            4'd15:   bg_rgb = 12'h120;
            default: bg_rgb = 12'hEDD;
        endcase
    end

    function automatic logic [4:0] font_row(input logic [7:0] ch, input logic [2:0] row);
        case (ch)
            "0": case (row)
                0: font_row=5'b01110; 1: font_row=5'b10001; 2: font_row=5'b10011;
                3: font_row=5'b10101; 4: font_row=5'b11001; 5: font_row=5'b10001;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "1": case (row)
                0: font_row=5'b00100; 1: font_row=5'b01100; 2: font_row=5'b00100;
                3: font_row=5'b00100; 4: font_row=5'b00100; 5: font_row=5'b00100;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "2": case (row)
                0: font_row=5'b01110; 1: font_row=5'b10001; 2: font_row=5'b00001;
                3: font_row=5'b00110; 4: font_row=5'b01000; 5: font_row=5'b10000;
                6: font_row=5'b11111; default: font_row=5'b00000; endcase
            "3": case (row)
                0: font_row=5'b11110; 1: font_row=5'b00001; 2: font_row=5'b00001;
                3: font_row=5'b01110; 4: font_row=5'b00001; 5: font_row=5'b00001;
                6: font_row=5'b11110; default: font_row=5'b00000; endcase
            "4": case (row)
                0: font_row=5'b00010; 1: font_row=5'b00110; 2: font_row=5'b01010;
                3: font_row=5'b10010; 4: font_row=5'b11111; 5: font_row=5'b00010;
                6: font_row=5'b00010; default: font_row=5'b00000; endcase
            "5": case (row)
                0: font_row=5'b11111; 1: font_row=5'b10000; 2: font_row=5'b11110;
                3: font_row=5'b00001; 4: font_row=5'b00001; 5: font_row=5'b10001;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "6": case (row)
                0: font_row=5'b01110; 1: font_row=5'b10000; 2: font_row=5'b11110;
                3: font_row=5'b10001; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "7": case (row)
                0: font_row=5'b11111; 1: font_row=5'b00001; 2: font_row=5'b00010;
                3: font_row=5'b00100; 4: font_row=5'b01000; 5: font_row=5'b01000;
                6: font_row=5'b01000; default: font_row=5'b00000; endcase
            "8": case (row)
                0: font_row=5'b01110; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b01110; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "9": case (row)
                0: font_row=5'b01110; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b01111; 4: font_row=5'b00001; 5: font_row=5'b00001;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "A": case (row)
                0: font_row=5'b01110; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b11111; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b10001; default: font_row=5'b00000; endcase
            "B": case (row)
                0: font_row=5'b11110; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b11110; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b11110; default: font_row=5'b00000; endcase
            "C": case (row)
                0: font_row=5'b01110; 1: font_row=5'b10001; 2: font_row=5'b10000;
                3: font_row=5'b10000; 4: font_row=5'b10000; 5: font_row=5'b10001;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "E": case (row)
                0: font_row=5'b11111; 1: font_row=5'b10000; 2: font_row=5'b10000;
                3: font_row=5'b11110; 4: font_row=5'b10000; 5: font_row=5'b10000;
                6: font_row=5'b11111; default: font_row=5'b00000; endcase
            "H": case (row)
                0: font_row=5'b10001; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b11111; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b10001; default: font_row=5'b00000; endcase
            "I": case (row)
                0: font_row=5'b01110; 1: font_row=5'b00100; 2: font_row=5'b00100;
                3: font_row=5'b00100; 4: font_row=5'b00100; 5: font_row=5'b00100;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "K": case (row)
                0: font_row=5'b10001; 1: font_row=5'b10010; 2: font_row=5'b10100;
                3: font_row=5'b11000; 4: font_row=5'b10100; 5: font_row=5'b10010;
                6: font_row=5'b10001; default: font_row=5'b00000; endcase
            "L": case (row)
                0: font_row=5'b10000; 1: font_row=5'b10000; 2: font_row=5'b10000;
                3: font_row=5'b10000; 4: font_row=5'b10000; 5: font_row=5'b10000;
                6: font_row=5'b11111; default: font_row=5'b00000; endcase
            "M": case (row)
                0: font_row=5'b10001; 1: font_row=5'b11011; 2: font_row=5'b10101;
                3: font_row=5'b10101; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b10001; default: font_row=5'b00000; endcase
            "N": case (row)
                0: font_row=5'b10001; 1: font_row=5'b11001; 2: font_row=5'b10101;
                3: font_row=5'b10011; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b10001; default: font_row=5'b00000; endcase
            "O": case (row)
                0: font_row=5'b01110; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b10001; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "P": case (row)
                0: font_row=5'b11110; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b11110; 4: font_row=5'b10000; 5: font_row=5'b10000;
                6: font_row=5'b10000; default: font_row=5'b00000; endcase
            "R": case (row)
                0: font_row=5'b11110; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b11110; 4: font_row=5'b10100; 5: font_row=5'b10010;
                6: font_row=5'b10001; default: font_row=5'b00000; endcase
            "S": case (row)
                0: font_row=5'b01111; 1: font_row=5'b10000; 2: font_row=5'b10000;
                3: font_row=5'b01110; 4: font_row=5'b00001; 5: font_row=5'b00001;
                6: font_row=5'b11110; default: font_row=5'b00000; endcase
            "T": case (row)
                0: font_row=5'b11111; 1: font_row=5'b00100; 2: font_row=5'b00100;
                3: font_row=5'b00100; 4: font_row=5'b00100; 5: font_row=5'b00100;
                6: font_row=5'b00100; default: font_row=5'b00000; endcase
            "U": case (row)
                0: font_row=5'b10001; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b10001; 4: font_row=5'b10001; 5: font_row=5'b10001;
                6: font_row=5'b01110; default: font_row=5'b00000; endcase
            "V": case (row)
                0: font_row=5'b10001; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b10001; 4: font_row=5'b10001; 5: font_row=5'b01010;
                6: font_row=5'b00100; default: font_row=5'b00000; endcase
            "W": case (row)
                0: font_row=5'b10001; 1: font_row=5'b10001; 2: font_row=5'b10001;
                3: font_row=5'b10101; 4: font_row=5'b10101; 5: font_row=5'b11011;
                6: font_row=5'b10001; default: font_row=5'b00000; endcase
            "Y": case (row)
                0: font_row=5'b10001; 1: font_row=5'b10001; 2: font_row=5'b01010;
                3: font_row=5'b00100; 4: font_row=5'b00100; 5: font_row=5'b00100;
                6: font_row=5'b00100; default: font_row=5'b00000; endcase
            default: font_row = 5'b00000;
        endcase
    endfunction

    logic signed [10:0] px_s, py_s;
    assign px_s = $signed({1'b0, px});
    assign py_s = $signed({1'b0, py});

    logic signed [10:0] aim_px, aim_py;
    assign aim_px = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
    assign aim_py = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);

    logic signed [11:0] dx, dy;
    logic [23:0]        dist_sq, r_sq;
    logic               in_ball;
    assign dx      = px_s - ball_x;
    assign dy      = py_s - ball_y;
    assign dist_sq = dx * dx + dy * dy;
    assign r_sq    = ball_r * ball_r;
    assign in_ball = pitch_active && (dist_sq <= r_sq);

    logic signed [11:0] hdx, hdy;
    logic [23:0]        hdist_sq, hr_sq;
    logic               in_hit_ball;
    assign hdx         = px_s - hit_ball_x;
    assign hdy         = py_s - hit_ball_y;
    assign hdist_sq    = hdx * hdx + hdy * hdy;
    assign hr_sq       = hit_ball_r * hit_ball_r;
    assign in_hit_ball = hit_anim_active && (hdist_sq <= hr_sq);

    logic in_trail_dot;
    always_comb begin
        logic signed [11:0] tdx, tdy;
        integer k;
        in_trail_dot = 1'b0;
        if (pitch_active) begin
            for (k = 0; k < 16; k = k + 1) begin
                if (trail_valid[k]) begin
                    tdx = px_s - trail_x[k];
                    tdy = py_s - trail_y[k];
                    if ((tdx >= -12'sd1 && tdx <= 12'sd1) &&
                        (tdy >= -12'sd1 && tdy <= 12'sd1)) begin
                        in_trail_dot = 1'b1;
                    end
                end
            end
        end
    end

    logic signed [11:0] adx, ady;
    logic [23:0]        adist_sq;
    logic               in_aim_circle;
    assign adx           = px_s - aim_px;
    assign ady           = py_s - aim_py;
    assign adist_sq      = adx * adx + ady * ady;
    assign in_aim_circle = (pitch_state == STATE_AIM) &&
                           (adist_sq >= 24'd9) && (adist_sq <= 24'd16);

    logic in_zone;
    assign in_zone = (
        (((px >= 10'd338 && px <= 10'd339) || (px >= 10'd395 && px <= 10'd396)) && (py >= 10'd220 && py <= 10'd280)) ||
        (((py >= 10'd220 && py <= 10'd221) || (py >= 10'd279 && py <= 10'd280)) && (px >= 10'd338 && px <= 10'd396))
    );

    logic in_ui_cross, in_ui_text;
    logic show_ui, show_up, show_down, show_left, show_right;

    assign show_ui    = (pitch_state == STATE_TYPE) || (pitch_state == STATE_CONFIRM);
    assign show_up    = show_ui && !((pitch_state == STATE_CONFIRM) && (pitch_type == PITCH_4SEAM)  && !blink_on);
    assign show_left  = show_ui && !((pitch_state == STATE_CONFIRM) && (pitch_type == PITCH_CURVE)  && !blink_on);
    assign show_down  = show_ui && !((pitch_state == STATE_CONFIRM) && (pitch_type == PITCH_SPLIT)  && !blink_on);
    assign show_right = show_ui && !((pitch_state == STATE_CONFIRM) && (pitch_type == PITCH_SINKER) && !blink_on);

    always_comb begin
        logic signed [10:0] cdx, cdy;
        logic [9:0] tx, ty;
        logic [2:0] char_idx, col_idx, row_idx;
        logic [7:0] ch;
        logic [4:0] bits;
        logic arr_up, arr_down, arr_left, arr_right, arr_center;
        logic txt_up, txt_down, txt_left, txt_right;

        cdx = px_s - $signed({1'b0, CROSS_CX});
        cdy = py_s - $signed({1'b0, CROSS_CY});

        arr_center = (cdx == 11'sd0) && (cdy == 11'sd0);
        arr_up     = ((cdx == 11'sd0) && (cdy >= -11'sd16 && cdy < 11'sd0)) ||
                     ((cdy >= -11'sd22 && cdy <= -11'sd16) && (cdx >= -(cdy + 11'sd22)) && (cdx <= (cdy + 11'sd22)));
        arr_down   = ((cdx == 11'sd0) && (cdy > 11'sd0 && cdy <= 11'sd16)) ||
                     ((cdy >= 11'sd16 && cdy <= 11'sd22) && (cdx >= -(11'sd22 - cdy)) && (cdx <= (11'sd22 - cdy)));
        arr_left   = ((cdy == 11'sd0) && (cdx >= -11'sd16 && cdx < 11'sd0)) ||
                     ((cdx >= -11'sd22 && cdx <= -11'sd16) && (cdy >= -(cdx + 11'sd22)) && (cdy <= (cdx + 11'sd22)));
        arr_right  = ((cdy == 11'sd0) && (cdx > 11'sd0 && cdx <= 11'sd16)) ||
                     ((cdx >= 11'sd16 && cdx <= 11'sd22) && (cdy >= -(11'sd22 - cdx)) && (cdy <= (11'sd22 - cdx)));

        in_ui_cross = (show_ui && arr_center) ||
                      (show_up && arr_up) || (show_down && arr_down) ||
                      (show_left && arr_left) || (show_right && arr_right);

        txt_up = 1'b0; txt_down = 1'b0; txt_left = 1'b0; txt_right = 1'b0;
        ch = 8'h20;

        if (px >= 10'd305 && px < 10'd335 && py >= 10'd30 && py < 10'd37) begin
            tx = px - 10'd305; ty = py - 10'd30;
            char_idx = tx / 10'd6; col_idx = tx % 10'd6; row_idx = ty[2:0];
            if (col_idx < 3'd5) begin
                case (char_idx)
                    3'd0: ch="4"; 3'd1: ch="S"; 3'd2: ch="E"; 3'd3: ch="A"; 3'd4: ch="M"; default: ch=" ";
                endcase
                bits = font_row(ch, row_idx);
                txt_up = bits[4 - col_idx];
            end
        end
        else if (px >= 10'd305 && px < 10'd335 && py >= 10'd88 && py < 10'd95) begin
            tx = px - 10'd305; ty = py - 10'd88;
            char_idx = tx / 10'd6; col_idx = tx % 10'd6; row_idx = ty[2:0];
            if (col_idx < 3'd5) begin
                case (char_idx)
                    3'd0: ch="S"; 3'd1: ch="P"; 3'd2: ch="L"; 3'd3: ch="I"; 3'd4: ch="T"; default: ch=" ";
                endcase
                bits = font_row(ch, row_idx);
                txt_down = bits[4 - col_idx];
            end
        end
        else if (px >= 10'd263 && px < 10'd293 && py >= 10'd59 && py < 10'd66) begin
            tx = px - 10'd263; ty = py - 10'd59;
            char_idx = tx / 10'd6; col_idx = tx % 10'd6; row_idx = ty[2:0];
            if (col_idx < 3'd5) begin
                case (char_idx)
                    3'd0: ch="C"; 3'd1: ch="U"; 3'd2: ch="R"; 3'd3: ch="V"; 3'd4: ch="E"; default: ch=" ";
                endcase
                bits = font_row(ch, row_idx);
                txt_left = bits[4 - col_idx];
            end
        end
        else if (px >= 10'd348 && px < 10'd384 && py >= 10'd59 && py < 10'd66) begin
            tx = px - 10'd348; ty = py - 10'd59;
            char_idx = tx / 10'd6; col_idx = tx % 10'd6; row_idx = ty[2:0];
            if (col_idx < 3'd5) begin
                case (char_idx)
                    3'd0: ch="S"; 3'd1: ch="I"; 3'd2: ch="N"; 3'd3: ch="K"; 3'd4: ch="E"; 3'd5: ch="R"; default: ch=" ";
                endcase
                bits = font_row(ch, row_idx);
                txt_right = bits[4 - col_idx];
            end
        end

        in_ui_text = (show_up && txt_up) || (show_down && txt_down) ||
                     (show_left && txt_left) || (show_right && txt_right);
    end

    // 投手端畫面中上方顯示 OUT / HIT（X: 284~356, Y: 105~133）
    logic        in_result_txt;
    logic [11:0] result_txt_rgb;
    always_comb begin
        logic [2:0] r_idx, r_col, r_row;
        logic [7:0] rch;
        logic [4:0] rbits;

        in_result_txt  = 1'b0;
        result_txt_rgb = 12'h000;

        if (hit_result_show &&
            px >= 10'd284 && px < 10'd356 &&
            py >= 10'd105 && py < 10'd133) begin
            r_idx = (px - 10'd284) / 10'd24;
            r_col = ((px - 10'd284) % 10'd24) >> 2;
            r_row = (py - 10'd105) >> 2;
            if (r_col < 3'd5) begin
                if (hit_result_is_hit) begin
                    case (r_idx)
                        3'd0: rch = "H"; 3'd1: rch = "I"; 3'd2: rch = "T"; default: rch = " ";
                    endcase
                    result_txt_rgb = 12'h0F0;
                end else begin
                    case (r_idx)
                        3'd0: rch = "O"; 3'd1: rch = "U"; 3'd2: rch = "T"; default: rch = " ";
                    endcase
                    result_txt_rgb = 12'hF22;
                end
                rbits = font_row(rch, r_row);
                if (rbits[4 - r_col])
                    in_result_txt = 1'b1;
            end
        end
    end

    logic        in_sb;
    logic [11:0] sb_rgb;

    always_comb begin
        logic [9:0] sx, sy;
        logic [9:0] tx, ty;
        logic [2:0] char_idx, col_idx, row_idx;
        logic [7:0] ch;
        logic [4:0] bits;
        logic signed [10:0] bdx, bdy;
        logic signed [10:0] ldx, ldy;

        in_sb  = 1'b0;
        sb_rgb = 12'h000;
        ch     = 8'h20;

        if (px >= 10'd460 && px < 10'd628 && py >= 10'd400 && py < 10'd470) begin
            in_sb = 1'b1;
            sx = px - 10'd460;
            sy = py - 10'd400;

            sb_rgb = 12'h123;

            if (sx == 10'd0 || sx == 10'd167 || sy == 10'd0 || sy == 10'd69) begin
                sb_rgb = 12'h89A;
            end
            else if (sy == 10'd23 || sy == 10'd46) begin
                sb_rgb = 12'h567;
            end
            else if (sy < 10'd23 && sx < 10'd116) begin
                if (sx < 10'd6) begin
                    sb_rgb = 12'h02B;
                end
                else if (sx >= 10'd84) begin
                    sb_rgb = 12'hFFF;
                    if (sx >= 10'd95 && sx < 10'd105 && sy >= 10'd5 && sy < 10'd19) begin
                        col_idx = (sx - 10'd95) >> 1;
                        row_idx = (sy - 10'd5) >> 1;
                        ch = 8'h30 + {4'd0, away_score};
                        bits = font_row(ch, row_idx);
                        if (bits[4 - col_idx]) sb_rgb = 12'h000;
                    end
                end
                else begin
                    sb_rgb = 12'h234;
                    if (sx >= 10'd14 && sx < 10'd62 && sy >= 10'd5 && sy < 10'd19) begin
                        tx = sx - 10'd14; ty = sy - 10'd5;
                        char_idx = tx / 10'd12; col_idx = (tx % 10'd12) >> 1; row_idx = ty >> 1;
                        if (col_idx < 3'd5) begin
                            case (char_idx)
                                3'd0: ch="A"; 3'd1: ch="W"; 3'd2: ch="A"; 3'd3: ch="Y"; default: ch=" ";
                            endcase
                            bits = font_row(ch, row_idx);
                            if (bits[4 - col_idx]) sb_rgb = 12'hFFF;
                        end
                    end
                end
            end
            else if (sy > 10'd23 && sy < 10'd46 && sx < 10'd116) begin
                if (sx < 10'd6) begin
                    sb_rgb = 12'h06A;
                end
                else if (sx >= 10'd84) begin
                    sb_rgb = 12'hFFF;
                    if (sx >= 10'd95 && sx < 10'd105 && sy >= 10'd28 && sy < 10'd42) begin
                        col_idx = (sx - 10'd95) >> 1;
                        row_idx = (sy - 10'd28) >> 1;
                        ch = 8'h30 + {4'd0, home_score};
                        bits = font_row(ch, row_idx);
                        if (bits[4 - col_idx]) sb_rgb = 12'h000;
                    end
                end
                else begin
                    sb_rgb = 12'h234;
                    if (sx >= 10'd14 && sx < 10'd62 && sy >= 10'd28 && sy < 10'd42) begin
                        tx = sx - 10'd14; ty = sy - 10'd28;
                        char_idx = tx / 10'd12; col_idx = (tx % 10'd12) >> 1; row_idx = ty >> 1;
                        if (col_idx < 3'd5) begin
                            case (char_idx)
                                3'd0: ch="H"; 3'd1: ch="O"; 3'd2: ch="M"; 3'd3: ch="E"; default: ch=" ";
                            endcase
                            bits = font_row(ch, row_idx);
                            if (bits[4 - col_idx]) sb_rgb = 12'hFFF;
                        end
                    end
                end
            end
            else if (sy < 10'd46 && sx >= 10'd116) begin
                sb_rgb = 12'h112;
                bdx = $signed({1'b0, sx}) - 11'sd142;
                bdy = $signed({1'b0, sy}) - 11'sd14;
                if ((bdx < 0 ? -bdx : bdx) + (bdy < 0 ? -bdy : bdy) <= 11'sd8) begin
                    sb_rgb = bases[1] ? 12'hF11 : 12'hFFF;
                end
                bdx = $signed({1'b0, sx}) - 11'sd131;
                bdy = $signed({1'b0, sy}) - 11'sd25;
                if ((bdx < 0 ? -bdx : bdx) + (bdy < 0 ? -bdy : bdy) <= 11'sd8) begin
                    sb_rgb = bases[2] ? 12'hF11 : 12'hFFF;
                end
                bdx = $signed({1'b0, sx}) - 11'sd153;
                bdy = $signed({1'b0, sy}) - 11'sd25;
                if ((bdx < 0 ? -bdx : bdx) + (bdy < 0 ? -bdy : bdy) <= 11'sd8) begin
                    sb_rgb = bases[0] ? 12'hF11 : 12'hFFF;
                end
            end
            else if (sy > 10'd46) begin
                sb_rgb = 12'h112;

                if (sx >= 10'd12 && sx < 10'd17 && sy >= 10'd54 && sy < 10'd61) begin
                    bits = font_row("B", sy - 10'd54);
                    if (bits[4 - (sx - 10'd12)]) sb_rgb = 12'hFFF;
                end
                else if (sx >= 10'd70 && sx < 10'd75 && sy >= 10'd54 && sy < 10'd61) begin
                    bits = font_row("S", sy - 10'd54);
                    if (bits[4 - (sx - 10'd70)]) sb_rgb = 12'hFFF;
                end
                else if (sx >= 10'd116 && sx < 10'd121 && sy >= 10'd54 && sy < 10'd61) begin
                    bits = font_row("O", sy - 10'd54);
                    if (bits[4 - (sx - 10'd116)]) sb_rgb = 12'hFFF;
                end

                ldy = $signed({1'b0, sy}) - 11'sd57;
                if (ldy >= -11'sd4 && ldy <= 11'sd4) begin
                    ldx = $signed({1'b0, sx}) - 11'sd28;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (balls >= 2'd1) ? 12'h0E0 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd40;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (balls >= 2'd2) ? 12'h0E0 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd52;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (balls >= 2'd3) ? 12'h0E0 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd86;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (strikes >= 2'd1) ? 12'hFE0 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd98;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (strikes >= 2'd2) ? 12'hFE0 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd132;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (outs >= 2'd1) ? 12'hF11 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd144;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (outs >= 2'd2) ? 12'hF11 : 12'hFFF;
                end
            end
        end
    end

    logic        video_on_d, in_ball_d, in_hit_ball_d, in_trail_d, in_aim_d, in_zone_d;
    logic        in_ui_cross_d, in_ui_text_d, in_result_txt_d, in_sb_d;
    logic [11:0] result_txt_rgb_d, sb_rgb_d;

    always_ff @(posedge clk_25m) begin
        video_on_d       <= video_on;
        in_ball_d        <= in_ball;
        in_hit_ball_d    <= in_hit_ball;
        in_trail_d       <= in_trail_dot;
        in_aim_d         <= in_aim_circle;
        in_zone_d        <= in_zone;
        in_ui_cross_d    <= in_ui_cross;
        in_ui_text_d     <= in_ui_text;
        in_result_txt_d  <= in_result_txt;
        result_txt_rgb_d <= result_txt_rgb;
        in_sb_d          <= in_sb;
        sb_rgb_d         <= sb_rgb;
    end

    always_comb begin
        if (!video_on_d) begin
            {vgaRed, vgaGreen, vgaBlue} = 12'h000;
        end else if (in_sb_d) begin
            {vgaRed, vgaGreen, vgaBlue} = sb_rgb_d;
        end else if (in_result_txt_d) begin
            {vgaRed, vgaGreen, vgaBlue} = result_txt_rgb_d;
        end else if (in_hit_ball_d || in_ball_d) begin
            {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        end else if (in_trail_d) begin
            {vgaRed, vgaGreen, vgaBlue} = 12'hF00;
        end else if (in_ui_text_d || in_ui_cross_d) begin
            {vgaRed, vgaGreen, vgaBlue} = 12'hFF0;
        end else if (in_aim_d) begin
            {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        end else if (in_zone_d) begin
            {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        end else begin
            {vgaRed, vgaGreen, vgaBlue} = bg_rgb;
        end
    end
endmodule