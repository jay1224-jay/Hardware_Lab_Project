module top_pitch (
    input  logic        clk,        // 100MHz
    input  logic        rst,        // Reset
    // button
    input  logic        btnR,       // 確定球路 & 確定投球位置
    input  logic        btnL,       // 取消重選 
    //joystick
    input  logic        JSTK_MISO,
    output logic        JSTK_MOSI,
    output logic        JSTK_SCLK,
    output logic        JSTK_CS,
    //handshake
    output logic        pmod_valid,
    output logic [4:0]  pmod_tx_data,
    input  logic        pmod_ack_in,
    //vga
    output logic        hsync,
    output logic        vsync,
    output logic [3:0]  vgaRed,
    output logic [3:0]  vgaGreen,
    output logic [3:0]  vgaBlue,
    //debug
    output logic [15:0] LED
);
    // 1. 除頻 100MHz -> 25MHZ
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

    // 死區判斷（100MHz）
    logic up_done, down_done, left_done, right_done;
    assign up_done    = (jstk_y_axis < 8'd116);
    assign down_done  = (jstk_y_axis > 8'd140);
    assign left_done  = (jstk_x_axis > 10'd552);
    assign right_done = (jstk_x_axis < 10'd472);

    // 同步器（100MHz -> 25MHz）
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

    // buttun debounce and onepulse（100MHz）
    logic btnR_debounced, btnL_debounced, btnR_1pulse, btnL_1pulse;
    debounce debounce_btnR (.clk(clk), .pb(btnR), .pb_debounced(btnR_debounced));
    debounce debounce_btnL (.clk(clk), .pb(btnL), .pb_debounced(btnL_debounced));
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
        if (rst) begin
            vsync_delay <= 1'b1;
        end else begin
            vsync_delay <= vsync;
        end
    end

    assign frame_tick = vsync_delay && !vsync;

    // 4. 投手狀態機
    logic [1:0] pitch_type;
    logic [4:0] aim_x, aim_y;
    logic       pitch_start, pitch_done;
    logic [2:0] pitch_state;

    logic [15:0] pitcher_led;
    pitcher u_pitcher (
        .clk         (clk_25m),
        .rst         (rst),
        .tick_60hz   (frame_tick),
        .up          (up),
        .down        (down),
        .left        (left),
        .right       (right),
        .btn_confirm (btnR_1pulse), // 用 btnR 確認球路、確認投球位置
        .btn_cancel  (btnL_1pulse), // 用 btnL 取消重選
        .pitch_done  (pitch_done),
        .pitch_type  (pitch_type),
        .aim_x       (aim_x),
        .aim_y       (aim_y),
        .pitch_start (pitch_start),
        .state_out   (pitch_state),
        .LED         (pitcher_led)
    );

    // 5. 軌跡計算（含紅點軌跡紀錄）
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

    // 6. 畫面渲染（預設 0:0、一二壘有人、1 壞球 / 1 好球 / 1 出局）
    logic [3:0] away_score = 4'd0;
    logic [3:0] home_score = 4'd0;
    logic [1:0] sb_balls   = 2'd1;   // B: 1 綠 2 白
    logic [1:0] sb_strikes = 2'd1;   // S: 1 黃 1 白
    logic [1:0] sb_outs    = 2'd1;   // O: 1 紅 1 白
    logic [2:0] sb_bases   = 3'b011; // {3B, 2B, 1B}，一二壘紅、三壘白

    renderer u_render (
        .clk_25m      (clk_25m),
        .rst          (rst),
        .frame_tick   (frame_tick),
        .video_on     (valid),
        .px           (h_cnt),
        .py           (v_cnt),
        .pitch_type   (pitch_type),
        .aim_x        (aim_x),
        .aim_y        (aim_y),
        .ball_x       (ball_x),
        .ball_y       (ball_y),
        .ball_r       (ball_r),
        .pitch_active (pitch_active),
        .pitch_state  (pitch_state),
        .trail_x      (trail_x),
        .trail_y      (trail_y),
        .trail_valid  (trail_valid),
        .away_score   (away_score),
        .home_score   (home_score),
        .balls        (sb_balls),
        .strikes      (sb_strikes),
        .outs         (sb_outs),
        .bases        (sb_bases),
        .vgaRed       (vgaRed),
        .vgaGreen     (vgaGreen),
        .vgaBlue      (vgaBlue)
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

// Handshake 傳送狀態機（含 tx_busy_seen 保護與即時 LED 監控）
    send_state_t send_state;
    logic        tx_start;
    logic [4:0]  tx_data;
    logic        tx_busy;
    logic        tx_sent;
    logic        tx_busy_seen;

    logic [1:0]  latched_type;
    logic [4:0]  latched_x, latched_y;
    logic [2:0]  tx_done_led;

    always_ff @(posedge clk) begin
        if (rst) begin
            send_state   <= SEND_IDLE;
            tx_start     <= 1'b0;
            tx_data      <= 5'd0;
            tx_sent      <= 1'b0;
            tx_busy_seen <= 1'b0;
            tx_done_led  <= 3'b000;
            latched_type <= 2'd0;
            latched_x    <= 5'd16;
            latched_y    <= 5'd16;
        end else begin
            tx_start <= 1'b0; // 預設 0，維持單拍脈衝

            case (send_state)
                SEND_IDLE: begin
                    tx_sent      <= 1'b0;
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
                    if (!tx_sent && !tx_busy) begin
                        tx_data      <= {3'd0, latched_type};
                        tx_start     <= 1'b1;
                        tx_sent      <= 1'b1;
                        tx_busy_seen <= 1'b0;
                    end else if (tx_sent) begin
                        if (tx_busy) tx_busy_seen <= 1'b1;
                        if (tx_busy_seen && !tx_busy) begin
                            tx_sent        <= 1'b0;
                            tx_busy_seen   <= 1'b0;
                            tx_done_led[0] <= 1'b1;
                            send_state     <= SEND_AIM_X;
                        end
                    end
                end

                SEND_AIM_X: begin
                    if (!tx_sent && !tx_busy) begin
                        tx_data      <= latched_x;
                        tx_start     <= 1'b1;
                        tx_sent      <= 1'b1;
                        tx_busy_seen <= 1'b0;
                    end else if (tx_sent) begin
                        if (tx_busy) tx_busy_seen <= 1'b1;
                        if (tx_busy_seen && !tx_busy) begin
                            tx_sent        <= 1'b0;
                            tx_busy_seen   <= 1'b0;
                            tx_done_led[1] <= 1'b1;
                            send_state     <= SEND_AIM_Y;
                        end
                    end
                end

                SEND_AIM_Y: begin
                    if (!tx_sent && !tx_busy) begin
                        tx_data      <= latched_y;
                        tx_start     <= 1'b1;
                        tx_sent      <= 1'b1;
                        tx_busy_seen <= 1'b0;
                    end else if (tx_sent) begin
                        if (tx_busy) tx_busy_seen <= 1'b1;
                        if (tx_busy_seen && !tx_busy) begin
                            tx_sent        <= 1'b0;
                            tx_busy_seen   <= 1'b0;
                            tx_done_led[2] <= 1'b1;
                            send_state     <= SEND_IDLE;
                        end
                    end
                end
            endcase
        end
    end

    // 即時監控：
    // [15:12] 球種 | [11] 傳送中 | [10] tx_busy | [9] pmod_ack_in | [8] pmod_valid | [7:5] 完成燈 | [4:0] 投手狀態
    logic       is_locked;
    logic [1:0] disp_type;
    logic [4:0] disp_x, disp_y;

    assign is_locked = (pitch_state == 3'd2) || (pitch_state == 3'd3);
    assign disp_type = is_locked ? latched_type : pitch_type;
    assign disp_x    = is_locked ? latched_x    : aim_x;
    assign disp_y    = is_locked ? latched_y    : aim_y;

    // LED 配置：
    // [15:14] pitch_type  (2-bit：00直球 / 01滑球 / 10指叉 / 11伸卡)
    // [13:9]  aim_x       (5-bit：0~31，中心 16 = 10000)
    // [8:4]   aim_y       (5-bit：0~31，中心 16 = 10000)
    // [3]     傳送中      (send_state != SEND_IDLE)
    // [2:0]   tx_done_led (3次傳送完成燈：001 -> 011 -> 111)
    assign LED = {
        disp_type,                 // LED[15:14]
        disp_x,                    // LED[13:9]
        disp_y,                    // LED[8:4]
        (send_state != SEND_IDLE), // LED[3]
        tx_done_led                // LED[2:0]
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
        .rx_start      (),
        .rx_data       (),
        .pmod_valid_in (1'b0),
        .pmod_rx_data  (5'd0),
        .pmod_ack_out  ()
    );

endmodule