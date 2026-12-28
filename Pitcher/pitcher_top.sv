module top_pitch_vga (
    input  logic        clk,        // 100MHz (W5)
    input  logic        rst,        // Reset

    input  logic        btnR,       // 確定球路 & 確定投球位置 (T17)
    input  logic        btnL,       // 取消重選 (W19)

    input  logic        JSTK_MISO,
    output logic        JSTK_MOSI,
    output logic        JSTK_SCLK,
    output logic        JSTK_CS,

    output logic [5:0]  pmod_tx_data,
    output logic        pmod_valid_out,
    input  logic        pmod_ack_in,

    output logic [15:0] LED,

    output logic        hsync,
    output logic        vsync,
    output logic [3:0]  vga_r,
    output logic [3:0]  vga_g,
    output logic [3:0]  vga_b
);
    // 1. 除頻 100MHz -> 25MHz
    logic [1:0] div_cnt = 2'd0;
    logic       clk_25m;
    always_ff @(posedge clk) begin
        div_cnt <= div_cnt + 2'd1;
    end
    assign clk_25m = div_cnt[1];

    // 2. 搖桿模組 (100MHz 域)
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

    // 死區判斷（100MHz 域原始訊號）
    logic up_raw, down_raw, left_raw, right_raw;
    assign up_raw    = (jstk_y_axis < 8'd116);
    assign down_raw  = (jstk_y_axis > 8'd140);
    assign left_raw  = (jstk_x_axis > 10'd552);
    assign right_raw = (jstk_x_axis < 10'd472);

    // 搖桿方向 CDC 兩級同步器（100MHz -> 25MHz）
    logic up_meta, down_meta, left_meta, right_meta;
    logic up, down, left, right;
    always_ff @(posedge clk_25m) begin
        if (rst) begin
            up_meta    <= 1'b0; up    <= 1'b0;
            down_meta  <= 1'b0; down  <= 1'b0;
            left_meta  <= 1'b0; left  <= 1'b0;
            right_meta <= 1'b0; right <= 1'b0;
        end else begin
            up_meta    <= up_raw;    up    <= up_meta;
            down_meta  <= down_raw;  down  <= down_meta;
            left_meta  <= left_raw;  left  <= left_meta;
            right_meta <= right_raw; right <= right_meta;
        end
    end

    // btnR、btnL 除彈跳與上升沿偵測（25MHz 域）
    localparam integer BTN_DEBOUNCE_CYCLES = 250_000;

    logic btn_r_pulse, btn_l_pulse;
    logic br_meta, br_sync, br_deb, br_prev;
    logic [18:0] br_count;
    logic bl_meta, bl_sync, bl_deb, bl_prev;
    logic [18:0] bl_count;

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            br_meta <= 1'b0; br_sync <= 1'b0; br_deb <= 1'b0; br_prev <= 1'b0; br_count <= 19'd0;
            bl_meta <= 1'b0; bl_sync <= 1'b0; bl_deb <= 1'b0; bl_prev <= 1'b0; bl_count <= 19'd0;
        end else begin
            // btnR (確定球路 & 鎖定位置投球)
            br_meta <= btnR;
            br_sync <= br_meta;
            br_prev <= br_deb;
            if (br_sync == br_deb) begin
                br_count <= 19'd0;
            end else if (br_count == BTN_DEBOUNCE_CYCLES - 1) begin
                br_deb   <= br_sync;
                br_count <= 19'd0;
            end else begin
                br_count <= br_count + 19'd1;
            end

            // btnL (取消)
            bl_meta <= btnL;
            bl_sync <= bl_meta;
            bl_prev <= bl_deb;
            if (bl_sync == bl_deb) begin
                bl_count <= 19'd0;
            end else if (bl_count == BTN_DEBOUNCE_CYCLES - 1) begin
                bl_deb   <= bl_sync;
                bl_count <= 19'd0;
            end else begin
                bl_count <= bl_count + 19'd1;
            end
        end
    end
    assign btn_r_pulse = br_deb && !br_prev;
    assign btn_l_pulse = bl_deb && !bl_prev;

    // 3. VGA 時序控制
    logic       hsync_raw, vsync_raw;
    logic       video_on, frame_tick;
    logic [9:0] px, py;

    vga_sync u_vga (
        .clk_25m    (clk_25m),
        .rst        (rst),
        .hsync      (hsync_raw),
        .vsync      (vsync_raw),
        .video_on   (video_on),
        .px         (px),
        .py         (py),
        .frame_tick (frame_tick)
    );

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            hsync <= 1'b1;
            vsync <= 1'b1;
        end else begin
            hsync <= hsync_raw;
            vsync <= vsync_raw;
        end
    end

    // 4. 投手狀態機
    logic [1:0] pitch_type;
    logic [4:0] aim_x, aim_y;
    logic       pitch_start, pitch_done;
    logic [2:0] pitch_state;

    logic [5:0] tx_data;
    logic       tx_start;
    logic       tx_busy;
    logic [1:0] tx_field;
    logic [1:0] tx_state;
    logic       rx_start_unused;
    logic [5:0] rx_data_unused;
    logic       ack_unused;

    localparam logic [1:0] TX_IDLE      = 2'd0;
    localparam logic [1:0] TX_WAIT_BUSY = 2'd1;
    localparam logic [1:0] TX_WAIT_DONE = 2'd2;

    pitcher_test u_pitcher (
        .clk         (clk_25m),
        .rst         (rst),
        .tick_60hz   (frame_tick),
        .up          (up),
        .down        (down),
        .left        (left),
        .right       (right),
        .enter       (btn_r_pulse), // 同樣用 btnR 確認投球位置
        .btn_confirm (btn_r_pulse), // 用 btnR 確認球路
        .btn_cancel  (btn_l_pulse), // 用 btnL 取消重選
        .pitch_done  (pitch_done),
        .pitch_type  (pitch_type),
        .aim_x       (aim_x),
        .aim_y       (aim_y),
        .pitch_start (pitch_start),
        .state_out   (pitch_state),
        .LED         (LED)
    );

    // Send one 6-bit field per REQ/ACK transaction: aim_x, aim_y, pitch_type.
    handshake #(
        .WIDTH(6)
    ) pitcher_handshake (
        .clk(clk_25m),
        .rst(rst),
        .tx_start(tx_start),
        .tx_data(tx_data),
        .tx_busy(tx_busy),
        .pmod_valid(pmod_valid_out),
        .pmod_rx_data(pmod_tx_data),
        .pmod_ack_in(pmod_ack_in),
        .rx_start(rx_start_unused),
        .rx_data(rx_data_unused),
        .pmod_valid_in(1'b0),
        .pmod_tx_data(6'd0),
        .pmod_ack_out(ack_unused)
    );

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            tx_data  <= 6'd0;
            tx_start <= 1'b0;
            tx_field <= 2'd0;
            tx_state <= TX_IDLE;
        end else begin
            tx_start <= 1'b0;
            case (tx_state)
                TX_IDLE: begin
                    if (pitch_start) begin
                        tx_field <= 2'd0;
                        tx_data  <= {1'b0, aim_x};
                        tx_start <= 1'b1;
                        tx_state <= TX_WAIT_BUSY;
                    end
                end
                TX_WAIT_BUSY: begin
                    if (tx_busy)
                        tx_state <= TX_WAIT_DONE;
                end
                TX_WAIT_DONE: begin
                    if (!tx_busy) begin
                        case (tx_field)
                            2'd0: begin
                                tx_field <= 2'd1;
                                tx_data  <= {1'b0, aim_y};
                                tx_start <= 1'b1;
                                tx_state <= TX_WAIT_BUSY;
                            end
                            2'd1: begin
                                tx_field <= 2'd2;
                                tx_data  <= {4'd0, pitch_type};
                                tx_start <= 1'b1;
                                tx_state <= TX_WAIT_BUSY;
                            end
                            default: begin
                                tx_state <= TX_IDLE;
                            end
                        endcase
                    end
                end
                default: tx_state <= TX_IDLE;
            endcase
        end
    end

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
        .video_on     (video_on),
        .px           (px),
        .py           (py),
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
        .vga_r        (vga_r),
        .vga_g        (vga_g),
        .vga_b        (vga_b)
    );
endmodule

module vga_sync (
    input  logic       clk_25m,
    input  logic       rst,
    output logic       hsync,
    output logic       vsync,
    output logic       video_on,
    output logic [9:0] px,        // 0 ~ 639
    output logic [9:0] py,        // 0 ~ 479
    output logic       frame_tick // 每幀進入 blanking 時拉高 1 個 clock
);
    localparam H_DISPLAY = 640;
    localparam H_FRONT   = 16;
    localparam H_SYNC    = 96;
    localparam H_BACK    = 48;
    localparam H_TOTAL   = 800;

    localparam V_DISPLAY = 480;
    localparam V_FRONT   = 10;
    localparam V_SYNC    = 2;
    localparam V_BACK    = 33;
    localparam V_TOTAL   = 525;

    logic [9:0] h_cnt, v_cnt;

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            h_cnt <= 10'd0;
            v_cnt <= 10'd0;
        end else begin
            if (h_cnt == H_TOTAL - 1) begin
                h_cnt <= 10'd0;
                if (v_cnt == V_TOTAL - 1)
                    v_cnt <= 10'd0;
                else
                    v_cnt <= v_cnt + 10'd1;
            end else begin
                h_cnt <= h_cnt + 10'd1;
            end
        end
    end

    assign hsync      = ~(h_cnt >= (H_DISPLAY + H_FRONT) && h_cnt < (H_DISPLAY + H_FRONT + H_SYNC));
    assign vsync      = ~(v_cnt >= (V_DISPLAY + V_FRONT) && v_cnt < (V_DISPLAY + V_FRONT + V_SYNC));
    assign video_on   = (h_cnt < H_DISPLAY) && (v_cnt < V_DISPLAY);
    assign px         = h_cnt;
    assign py         = v_cnt;
    assign frame_tick = (h_cnt == 10'd0) && (v_cnt == V_DISPLAY);
endmodule