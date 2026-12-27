module top_pitch_vga (
    input  logic        clk,        // 100MHz (W5)
    input  logic        rst,        // Reset

    input  logic        btnR,       // 確定球路 & 確定投球位置 (T17)
    input  logic        btnL,       // 取消重選 (W19)

    input  logic        JSTK_MISO,
    output logic        JSTK_MOSI,
    output logic        JSTK_SCLK,
    output logic        JSTK_CS,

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

module pitcher_test (
    input  logic        clk,
    input  logic        rst,
    input  logic        tick_60hz,

    input  logic        up,
    input  logic        down,
    input  logic        left,
    input  logic        right,
    input  logic        enter,       // btnR：確定投球位置
    input  logic        btn_confirm, // btnR：確定球路
    input  logic        btn_cancel,  // btnL：取消重選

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
                    LED[4:0]  <= 5'b00001;
                    done_seen <= 1'b0;
                    aim_div   <= 3'd0;

                    if (up) begin
                        pitch_type <= PITCH_4SEAM;
                        LED[15:12] <= 4'b0001;
                        state      <= STATE_CONFIRM;
                    end else if (left) begin
                        pitch_type <= PITCH_CURVE;
                        LED[15:12] <= 4'b0010;
                        state      <= STATE_CONFIRM;
                    end else if (down) begin
                        pitch_type <= PITCH_SPLIT;
                        LED[15:12] <= 4'b0100;
                        state      <= STATE_CONFIRM;
                    end else if (right) begin
                        pitch_type <= PITCH_SINKER;
                        LED[15:12] <= 4'b1000;
                        state      <= STATE_CONFIRM;
                    end
                end

                STATE_CONFIRM: begin
                    LED[4:0] <= 5'b10000;

                    if (btn_confirm) begin
                        aim_x <= 5'd16;
                        aim_y <= 5'd16;
                        state <= STATE_AIM;
                    end else if (btn_cancel) begin
                        LED[15:12] <= 4'b0000;
                        state      <= STATE_TYPE;
                    end
                end

                STATE_AIM: begin
                    LED[4:0] <= 5'b00010;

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

                    if (enter) begin
                        state <= STATE_SEND;
                    end
                end

                STATE_SEND: begin
                    LED[4:0]    <= 5'b00100;
                    pitch_start <= 1'b1;
                    done_seen   <= 1'b0;
                    state       <= STATE_WAIT;
                end

                STATE_WAIT: begin
                    LED[4:0] <= 5'b01000;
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

    // 軌跡紅點陣列（最多 16 個點）
    output logic signed [10:0] trail_x [0:15],
    output logic signed [10:0] trail_y [0:15],
    output logic [15:0]        trail_valid
);
    parameter integer PITCH_FRAMES = 64;

    // 調整出手點：往中間移動、位置拉高，減少變化球往上飄的視覺錯覺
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

    integer i;

    always_comb begin
        // <<< 2 (乘以 4)，可投到好球帶外約 2~3 顆球的壞球範圍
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
            for (i = 0; i < 16; i = i + 1) begin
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

    // 計分板資訊欄輸入
    input  logic [3:0]         away_score, // 客隊分數 (0~9)
    input  logic [3:0]         home_score, // 主隊分數 (0~9)
    input  logic [1:0]         balls,      // 壞球 (0~3)
    input  logic [1:0]         strikes,    // 好球 (0~2)
    input  logic [1:0]         outs,       // 出局 (0~2)
    input  logic [2:0]         bases,      // 壘包狀態 {3B, 2B, 1B}

    output logic [3:0]         vga_r,
    output logic [3:0]         vga_g,
    output logic [3:0]         vga_b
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

    // 縮小後的十字箭頭中心座標（畫面正上方）
    localparam logic [9:0] CROSS_CX = 10'd320;
    localparam logic [9:0] CROSS_CY = 10'd62;

    // 閃爍計數器（每 16 幀約 0.26 秒切換一次）
    logic [4:0] blink_cnt;
    logic       blink_on;
    always_ff @(posedge clk_25m) begin
        if (rst)
            blink_cnt <= 5'd0;
        else if (frame_tick)
            blink_cnt <= blink_cnt + 5'd1;
    end
    assign blink_on = blink_cnt[3];

    // 1. BRAM 背景讀取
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

    // --- 5x7 點陣字型查表函式（含數字 0~9 與所需英文字母） ---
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

    // 2. 前景物件判斷
    logic signed [10:0] px_s, py_s;
    assign px_s = $signed({1'b0, px});
    assign py_s = $signed({1'b0, py});

    // 球體與準心座標換算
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

    // 紅點軌跡判斷（3x3 絕對值判斷，避免乘法溢位造成第二條紅線）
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

    // 白線空心圓圈準心（縮小為半徑 3~4 px）
    logic signed [11:0] adx, ady;
    logic [23:0]        adist_sq;
    logic               in_aim_circle;
    assign adx           = px_s - aim_px;
    assign ady           = py_s - aim_py;
    assign adist_sq      = adx * adx + ady * ady;
    assign in_aim_circle = (pitch_state == STATE_AIM) &&
                           (adist_sq >= 24'd9) && (adist_sq <= 24'd16);

    // 好球帶框
    logic in_zone;
    assign in_zone = (
        (((px >= 10'd338 && px <= 10'd339) || (px >= 10'd395 && px <= 10'd396)) && (py >= 10'd220 && py <= 10'd280)) ||
        (((py >= 10'd220 && py <= 10'd221) || (py >= 10'd279 && py <= 10'd280)) && (px >= 10'd338 && px <= 10'd396))
    );

    // --- 3. 縮小版十字箭頭與 1 倍球種文字（中心在 320, 62） ---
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

        // 縮小版十字線（主幹 ±16px，箭頭長 6px）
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

        // 1 倍字型：每字寬 6px（5px 圖形 + 1px 間距），高 7px
        // 上方：4SEAM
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
        // 下方：SPLIT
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
        // 左邊：CURVE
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
        // 右邊：SINKER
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

    // --- 4. 右下角轉播風格計分板 (X: 460~628, Y: 400~470) ---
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
            sx = px - 10'd460; // 0 ~ 167
            sy = py - 10'd400; // 0 ~ 69

            sb_rgb = 12'h123;

            if (sx == 10'd0 || sx == 10'd167 || sy == 10'd0 || sy == 10'd69) begin
                sb_rgb = 12'h89A;
            end
            else if (sy == 10'd23 || sy == 10'd46) begin
                sb_rgb = 12'h567;
            end
            // 客隊列 (AWAY + 白底黑字分數框)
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
            // 主隊列 (HOME + 白底黑字分數框)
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
            // 右上區域：三個菱形壘包（2B 在上，3B 在左，1B 在右，紅色有人、白色無人）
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
            // 底部 B / S / O 燈號列 (sy: 47 ~ 68)
            else if (sy > 10'd46) begin
                sb_rgb = 12'h112;

                // 字母 B (X: 12~16, Y: 54~60)
                if (sx >= 10'd12 && sx < 10'd17 && sy >= 10'd54 && sy < 10'd61) begin
                    bits = font_row("B", sy - 10'd54);
                    if (bits[4 - (sx - 10'd12)]) sb_rgb = 12'hFFF;
                end
                // 字母 S (X: 70~74, Y: 54~60)
                else if (sx >= 10'd70 && sx < 10'd75 && sy >= 10'd54 && sy < 10'd61) begin
                    bits = font_row("S", sy - 10'd54);
                    if (bits[4 - (sx - 10'd70)]) sb_rgb = 12'hFFF;
                end
                // 字母 O (X: 116~120, Y: 54~60)
                else if (sx >= 10'd116 && sx < 10'd121 && sy >= 10'd54 && sy < 10'd61) begin
                    bits = font_row("O", sy - 10'd54);
                    if (bits[4 - (sx - 10'd116)]) sb_rgb = 12'hFFF;
                end

                // 圓形燈號（先檢查 |ldx|<=4 與 |ldy|<=4，再用 32-bit 距離平方避免溢位）
                ldy = $signed({1'b0, sy}) - 11'sd57;
                if (ldy >= -11'sd4 && ldy <= 11'sd4) begin
                    // B：3 個圓形（中心 X = 28, 40, 52，綠色亮 / 白色暗）
                    ldx = $signed({1'b0, sx}) - 11'sd28;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (balls >= 2'd1) ? 12'h0E0 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd40;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (balls >= 2'd2) ? 12'h0E0 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd52;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (balls >= 2'd3) ? 12'h0E0 : 12'hFFF;

                    // S：2 個圓形（中心 X = 86, 98，黃色亮 / 白色暗）
                    ldx = $signed({1'b0, sx}) - 11'sd86;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (strikes >= 2'd1) ? 12'hFE0 : 12'hFFF;

                    ldx = $signed({1'b0, sx}) - 11'sd98;
                    if (ldx >= -11'sd4 && ldx <= 11'sd4 && (int'(ldx)*int'(ldx) + int'(ldy)*int'(ldy) <= 18))
                        sb_rgb = (strikes >= 2'd2) ? 12'hFE0 : 12'hFFF;

                    // O：2 個圓形（中心 X = 132, 144，紅色亮 / 白色暗）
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

    // 5. 延遲 1 拍與 BRAM 輸出對齊
    logic        video_on_d, in_ball_d, in_trail_d, in_aim_d, in_zone_d;
    logic        in_ui_cross_d, in_ui_text_d, in_sb_d;
    logic [11:0] sb_rgb_d;

    always_ff @(posedge clk_25m) begin
        video_on_d    <= video_on;
        in_ball_d     <= in_ball;
        in_trail_d    <= in_trail_dot;
        in_aim_d      <= in_aim_circle;
        in_zone_d     <= in_zone;
        in_ui_cross_d <= in_ui_cross;
        in_ui_text_d  <= in_ui_text;
        in_sb_d       <= in_sb;
        sb_rgb_d      <= sb_rgb;
    end

    // 6. 圖層疊加輸出
    always_comb begin
        if (!video_on_d) begin
            {vga_r, vga_g, vga_b} = 12'h000;
        end else if (in_sb_d) begin
            {vga_r, vga_g, vga_b} = sb_rgb_d; // 右下角轉播風格計分板
        end else if (in_ball_d) begin
            {vga_r, vga_g, vga_b} = 12'hFFF;  // 白色棒球
        end else if (in_trail_d) begin
            {vga_r, vga_g, vga_b} = 12'hF00;  // 紅色軌跡點
        end else if (in_ui_text_d || in_ui_cross_d) begin
            {vga_r, vga_g, vga_b} = 12'hFF0;  // 黃色十字箭頭與球種文字
        end else if (in_aim_d) begin
            {vga_r, vga_g, vga_b} = 12'hFFF;  // 白色空心圓圈準心
        end else if (in_zone_d) begin
            {vga_r, vga_g, vga_b} = 12'hFFF;  // 白色好球帶框
        end else begin
            {vga_r, vga_g, vga_b} = bg_rgb;   // BRAM 背景圖
        end
    end
endmodule

module joystick #(
    parameter integer ZONE_CENTER_X = 320,
    parameter integer ZONE_CENTER_Y = 360,
    parameter integer ZONE_SIZE = 160
) (
    input  logic       clk,       // 100 MHz
    input  logic       reset,     // synchronous, active high
    input  logic       miso,
    output logic       mosi,
    output logic       sclk,
    output logic       cs,
    output logic [8:0] x_position,
    output logic [7:0] y_position,
    output logic [9:0] x_axis,
    output logic [7:0] y_axis,
    output logic [7:0] buttons
);

    localparam integer CLK_DIV    = 500;
    localparam integer IDLE_TICKS = 10000;
    localparam integer CS_DELAY   = 1500;
    localparam integer BYTE_DELAY = 1000;

    logic [8:0]  tick_count;
    logic [13:0] idle_count;
    logic [10:0] wait_count;
    logic        busy;
    logic [2:0]  bit_count;
    logic [2:0]  byte_count;
    logic [7:0]  shift_reg;
    logic [7:0]  rx_byte [0:3];
    logic        frame_ready;

    logic [9:0]  x_raw, y_raw;
    logic [11:0] y_acc;
    logic [7:0]  y_filtered;
    logic signed [10:0] x_stick_delta, y_stick_delta;
    logic signed [17:0] x_stick_step, y_stick_step;
    logic signed [17:0] x_motion_acc, y_motion_acc;
    logic signed [17:0] x_motion_sum, y_motion_sum;

    localparam logic signed [10:0] DEADZONE = 11'sd20;
    localparam logic signed [17:0] MOTION_THRESHOLD = 18'sd8192;
    localparam integer BAT_WIDTH = 160;
    localparam integer BAT_HEIGHT = 32;
    localparam logic [8:0] X_MIN =
        (ZONE_CENTER_X - ZONE_SIZE / 2 - BAT_WIDTH / 2 + 1) / 2;
    localparam logic [8:0] X_MAX =
        (ZONE_CENTER_X + ZONE_SIZE / 2 - BAT_WIDTH / 2) / 2;
    localparam logic [7:0] Y_MIN =
        (ZONE_CENTER_Y - ZONE_SIZE / 2 - BAT_HEIGHT / 2 + 1) / 2;
    localparam logic [7:0] Y_MAX =
        (ZONE_CENTER_Y + ZONE_SIZE / 2 - BAT_HEIGHT / 2) / 2;

    always_ff @(posedge clk) begin
        if (reset) begin
            cs          <= 1'b1;
            sclk        <= 1'b0;
            tick_count  <= '0;
            idle_count  <= '0;
            wait_count  <= '0;
            busy        <= 1'b0;
            bit_count   <= '0;
            byte_count  <= '0;
            shift_reg   <= '0;
            frame_ready <= 1'b0;
            x_raw       <= 10'd512;
            y_raw       <= 10'd512;
            buttons     <= '0;
        end else begin
            frame_ready <= 1'b0;

            if (!busy) begin
                cs         <= 1'b1;
                sclk       <= 1'b0;
                tick_count <= '0;

                if (idle_count < IDLE_TICKS)
                    idle_count <= idle_count + 1'b1;
                else begin
                    idle_count <= '0;
                    busy       <= 1'b1;
                    cs         <= 1'b0;
                    wait_count <= CS_DELAY;
                    bit_count  <= '0;
                    byte_count <= '0;
                    shift_reg  <= '0;
                end
            end else if (wait_count != 0) begin
                wait_count <= wait_count - 1'b1;
            end else if (tick_count < CLK_DIV - 1) begin
                tick_count <= tick_count + 1'b1;
            end else begin
                tick_count <= '0;

                if (!sclk) begin
                    sclk      <= 1'b1;
                    shift_reg <= {shift_reg[6:0], miso};
                end else begin
                    sclk <= 1'b0;

                    if (bit_count != 3'd7) begin
                        bit_count <= bit_count + 1'b1;
                    end else begin
                        bit_count <= '0;

                        if (byte_count == 3'd4) begin
                            busy        <= 1'b0;
                            cs          <= 1'b1;
                            frame_ready <= 1'b1;
                            x_raw       <= {rx_byte[1][1:0], rx_byte[0]};
                            y_raw       <= {rx_byte[3][1:0], rx_byte[2]};
                            buttons     <= shift_reg;
                        end else begin
                            rx_byte[byte_count[1:0]] <= shift_reg;
                            byte_count <= byte_count + 1'b1;
                            wait_count <= BYTE_DELAY;
                        end
                    end
                end
            end
        end
    end

    assign mosi       = 1'b0;
    assign y_filtered = y_acc[11:4];
    assign x_axis     = x_raw;
    assign y_axis     = y_filtered;

    always_ff @(posedge clk) begin
        if (reset)
            y_acc <= 12'd2048;
        else if (frame_ready)
            y_acc <= y_acc - (y_acc >> 4) + y_raw[9:2];
    end

    always_comb begin
        x_stick_delta = 11'sd512 - $signed({1'b0, x_raw});
        y_stick_delta = ($signed({3'b000, y_filtered}) - 11'sd128) <<< 2;
        x_stick_step = x_stick_delta;
        y_stick_step = y_stick_delta;
        x_motion_sum = x_motion_acc + x_stick_step;
        y_motion_sum = y_motion_acc + y_stick_step;
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            x_position <= 9'd120;
            y_position <= Y_MIN + ((Y_MAX - Y_MIN) / 2);
            x_motion_acc <= '0;
            y_motion_acc <= '0;
        end else if (frame_ready) begin
            if (x_stick_delta >= -DEADZONE && x_stick_delta <= DEADZONE) begin
                x_motion_acc <= '0;
            end else if ((x_position >= X_MAX && x_stick_delta > DEADZONE) ||
                         (x_position <= X_MIN && x_stick_delta < -DEADZONE)) begin
                x_motion_acc <= '0;
            end else if (x_motion_sum >= MOTION_THRESHOLD) begin
                if (x_position < X_MAX) begin
                    x_position <= x_position + 1'b1;
                    x_motion_acc <= x_motion_sum - MOTION_THRESHOLD;
                end else begin
                    x_motion_acc <= '0;
                end
            end else if (x_motion_sum <= -MOTION_THRESHOLD) begin
                if (x_position > X_MIN) begin
                    x_position <= x_position - 1'b1;
                    x_motion_acc <= x_motion_sum + MOTION_THRESHOLD;
                end else begin
                    x_motion_acc <= '0;
                end
            end else begin
                x_motion_acc <= x_motion_sum;
            end

            if (y_stick_delta >= -DEADZONE && y_stick_delta <= DEADZONE) begin
                y_motion_acc <= '0;
            end else if ((y_position >= Y_MAX && y_stick_delta > DEADZONE) ||
                         (y_position <= Y_MIN && y_stick_delta < -DEADZONE)) begin
                y_motion_acc <= '0;
            end else if (y_motion_sum >= MOTION_THRESHOLD) begin
                if (y_position < Y_MAX) begin
                    y_position <= y_position + 1'b1;
                    y_motion_acc <= y_motion_sum - MOTION_THRESHOLD;
                end else begin
                    y_motion_acc <= '0;
                end
            end else if (y_motion_sum <= -MOTION_THRESHOLD) begin
                if (y_position > Y_MIN) begin
                    y_position <= y_position - 1'b1;
                    y_motion_acc <= y_motion_sum + MOTION_THRESHOLD;
                end else begin
                    y_motion_acc <= '0;
                end
            end else begin
                y_motion_acc <= y_motion_sum;
            end
        end
    end
endmodule