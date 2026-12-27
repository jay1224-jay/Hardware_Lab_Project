`timescale 1ns / 1ps

module top_pitch_vga (
    input  logic        clk,        // 100MHz (W5)
    input  logic        rst,        // Reset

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

    // 板機鍵除彈跳與上升沿偵測（25MHz 域）
    logic enter;
    logic btn_meta, btn_sync, btn_debounced, btn_prev;
    logic [18:0] btn_count;
    localparam integer BTN_DEBOUNCE_CYCLES = 250_000;

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            btn_meta      <= 1'b0;
            btn_sync      <= 1'b0;
            btn_debounced <= 1'b0;
            btn_prev      <= 1'b0;
            btn_count     <= 19'd0;
        end else begin
            btn_meta <= jstk_btn[0];
            btn_sync <= btn_meta;
            btn_prev <= btn_debounced;

            if (btn_sync == btn_debounced) begin
                btn_count <= 19'd0;
            end else if (btn_count == BTN_DEBOUNCE_CYCLES - 1) begin
                btn_debounced <= btn_sync;
                btn_count     <= 19'd0;
            end else begin
                btn_count <= btn_count + 19'd1;
            end
        end
    end
    assign enter = btn_debounced && !btn_prev;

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

    // 將 hsync / vsync 延遲 1 拍，與 renderer 內的 BRAM 輸出對齊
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

    pitcher_test u_pitcher (
        .clk         (clk_25m),
        .rst         (rst),
        .tick_60hz   (frame_tick),
        .up          (up),
        .down        (down),
        .left        (left),
        .right       (right),
        .enter       (enter),
        .pitch_done  (pitch_done),
        .pitch_type  (pitch_type),
        .aim_x       (aim_x),
        .aim_y       (aim_y),
        .pitch_start (pitch_start),
        .LED         (LED)
    );

    // 5. 軌跡計算
    logic signed [10:0] ball_x, ball_y;
    logic [5:0]         ball_r;
    logic               pitch_active;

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
        .pitch_done   (pitch_done)
    );

    // 6. 畫面渲染
    renderer u_render (
        .clk_25m      (clk_25m),
        .video_on     (video_on),
        .px           (px),
        .py           (py),
        .aim_x        (aim_x),
        .aim_y        (aim_y),
        .ball_x       (ball_x),
        .ball_y       (ball_y),
        .ball_r       (ball_r),
        .pitch_active (pitch_active),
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
    input  logic        enter,

    input  logic        pitch_done,

    output logic [1:0]  pitch_type,
    output logic [4:0]  aim_x,
    output logic [4:0]  aim_y,
    output logic        pitch_start,
    output logic [15:0] LED
);
    localparam logic [2:0] STATE_TYPE = 3'd0;
    localparam logic [2:0] STATE_AIM  = 3'd1;
    localparam logic [2:0] STATE_SEND = 3'd2;
    localparam logic [2:0] STATE_WAIT = 3'd3;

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
                    LED[3:0]  <= 4'b0001;
                    done_seen <= 1'b0;
                    aim_div   <= 3'd0;

                    if (up) begin
                        pitch_type <= PITCH_4SEAM;
                        LED[15:12] <= 4'b0001;
                        aim_x      <= 5'd16;
                        aim_y      <= 5'd16;
                        state      <= STATE_AIM;
                    end else if (left) begin
                        pitch_type <= PITCH_CURVE;
                        LED[15:12] <= 4'b0010;
                        aim_x      <= 5'd16;
                        aim_y      <= 5'd16;
                        state      <= STATE_AIM;
                    end else if (down) begin
                        pitch_type <= PITCH_SPLIT;
                        LED[15:12] <= 4'b0100;
                        aim_x      <= 5'd16;
                        aim_y      <= 5'd16;
                        state      <= STATE_AIM;
                    end else if (right) begin
                        pitch_type <= PITCH_SINKER;
                        LED[15:12] <= 4'b1000;
                        aim_x      <= 5'd16;
                        aim_y      <= 5'd16;
                        state      <= STATE_AIM;
                    end
                end

                STATE_AIM: begin
                    LED[3:0] <= 4'b0010;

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
                    LED[3:0]    <= 4'b0100;
                    pitch_start <= 1'b1;
                    done_seen   <= 1'b0;
                    state       <= STATE_WAIT;
                end

                STATE_WAIT: begin
                    LED[3:0] <= 4'b1000;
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
    output logic               pitch_done
);
    parameter integer PITCH_FRAMES = 64;

    parameter signed [10:0] PITCH_START_X = 11'sd178;
    parameter signed [10:0] PITCH_START_Y = 11'sd192;

    localparam signed [10:0] ZONE_CX = 11'sd367;
    localparam signed [10:0] ZONE_CY = 11'sd250;

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1; // 滑球（左下斜向急墜）
    localparam logic [1:0] PITCH_SPLIT  = 2'd2; // 指叉球（垂直急墜）
    localparam logic [1:0] PITCH_SINKER = 2'd3; // 伸卡球（右下斜向急墜）

    logic [6:0]         frame_cnt;
    logic signed [10:0] target_x, target_y;
    logic [1:0]         cur_pitch_type;

    logic signed [10:0] break_x, break_y;
    logic signed [23:0] split_drop;
    logic signed [18:0] dx, dy;

    always_comb begin
        target_x = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 1);
        target_y = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 1);

        // 晚期急墜因子：t^2 * (64 - t)
        split_drop = $signed({1'b0, frame_cnt}) * $signed({1'b0, frame_cnt}) * $signed(7'd64 - frame_cnt);

        break_x = 11'sd0;
        break_y = 11'sd0;
        case (cur_pitch_type)
            PITCH_4SEAM: begin
                break_x = 11'sd0;
                break_y = 11'sd0;
            end
            PITCH_CURVE: begin
                // 滑球：中段偏右上，最後往「左下」斜線急墜進準心
                break_x =  (split_drop >>> 11);
                break_y = -(split_drop >>> 11);
            end
            PITCH_SPLIT: begin
                // 指叉球：前段像直球，最後垂直急墜進準心
                break_x = 11'sd0;
                break_y = -(split_drop >>> 10);
            end
            PITCH_SINKER: begin
                // 伸卡球：中段偏左上，最後往「右下」斜線急墜進準心
                break_x = -(split_drop >>> 11);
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
        end else begin
            pitch_done <= 1'b0;

            if (pitch_start && !pitch_active) begin
                pitch_active   <= 1'b1;
                frame_cnt      <= 7'd1; // 直接從 t=1 開始，減少在出手點多停 1 幀
                cur_pitch_type <= pitch_type;
                ball_x         <= PITCH_START_X;
                ball_y         <= PITCH_START_Y;
                ball_r         <= 6'd12;
            end else if (pitch_active && frame_tick) begin
                if (frame_cnt < PITCH_FRAMES) begin
                    frame_cnt <= frame_cnt + 7'd1;
                    ball_x    <= PITCH_START_X + dx[10:0] + break_x;
                    ball_y    <= PITCH_START_Y + dy[10:0] + break_y;
                    ball_r    <= 6'd12 - (frame_cnt >> 3);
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
    input  logic               video_on,
    input  logic [9:0]         px,
    input  logic [9:0]         py,
    input  logic [4:0]         aim_x,
    input  logic [4:0]         aim_y,
    input  logic signed [10:0] ball_x,
    input  logic signed [10:0] ball_y,
    input  logic [5:0]         ball_r,
    input  logic               pitch_active,

    output logic [3:0]         vga_r,
    output logic [3:0]         vga_g,
    output logic [3:0]         vga_b
);
    localparam signed [10:0] ZONE_CX = 11'sd367;
    localparam signed [10:0] ZONE_CY = 11'sd250;

    // 1. BRAM 背景讀取（320x240 -> 640x480 放大 2 倍）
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

    // 4-bit 調色盤轉換（請依你產生 .coe 時的實際色表替換數值）
    always_comb begin
        case (background_index)
            4'd0:    bg_rgb = 12'hEDD; // 黑
            4'd1:    bg_rgb = 12'h8A4; // 白
            4'd2:    bg_rgb = 12'h693; // 深草綠
            4'd3:    bg_rgb = 12'hB74; // 亮草綠
            4'd4:    bg_rgb = 12'h864; // 紅土/內野
            4'd5:    bg_rgb = 12'h753; // 淺土色
            4'd6:    bg_rgb = 12'h253; // 天空藍
            4'd7:    bg_rgb = 12'h244; // 淺藍
            4'd8:    bg_rgb = 12'h243; // 灰
            4'd9:    bg_rgb = 12'h242; // 深灰
            4'd10:   bg_rgb = 12'h143; // 紅
            4'd11:   bg_rgb = 12'h322; // 黃
            4'd12:   bg_rgb = 12'h123; // 深棕
            4'd13:   bg_rgb = 12'h112; // 深藍
            4'd14:   bg_rgb = 12'h101; // 淺灰
            4'd15:   bg_rgb = 12'h120; // 膚色/橘
            default: bg_rgb = 12'hEDD;
        endcase
    end

    // 2. 前景物件判斷（統一轉成有號數比較）
    logic signed [10:0] px_s, py_s;
    assign px_s = $signed({1'b0, px});
    assign py_s = $signed({1'b0, py});

    logic signed [10:0] aim_px, aim_py;
    assign aim_px = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 1);
    assign aim_py = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 1);

    logic signed [11:0] dx, dy;
    logic [23:0]        dist_sq, r_sq;
    logic               in_ball;
    assign dx      = px_s - ball_x;
    assign dy      = py_s - ball_y;
    assign dist_sq = dx * dx + dy * dy;
    assign r_sq    = ball_r * ball_r;
    assign in_ball = pitch_active && (dist_sq <= r_sq);

    logic in_aim;
    assign in_aim = ((py_s == aim_py) && (px_s >= aim_px - 11'sd3) && (px_s <= aim_px + 11'sd3)) ||
                    ((px_s == aim_px) && (py_s >= aim_py - 11'sd3) && (py_s <= aim_py + 11'sd3));

    logic in_zone;
    assign in_zone = (
        (((px >= 10'd338 && px <= 10'd339) || (px >= 10'd395 && px <= 10'd396)) && (py >= 10'd220 && py <= 10'd280)) ||
        (((py >= 10'd220 && py <= 10'd221) || (py >= 10'd279 && py <= 10'd280)) && (px >= 10'd338 && px <= 10'd396))
    );

    // 3. 將 video_on 與前景旗標延遲 1 拍，與 BRAM 的輸出同步
    logic video_on_d, in_ball_d, in_aim_d, in_zone_d;
    always_ff @(posedge clk_25m) begin
        video_on_d <= video_on;
        in_ball_d  <= in_ball;
        in_aim_d   <= in_aim;
        in_zone_d  <= in_zone;
    end

    // 4. 圖層疊加輸出
    always_comb begin
        if (!video_on_d) begin
            {vga_r, vga_g, vga_b} = 12'h000;
        end else if (in_ball_d) begin
            {vga_r, vga_g, vga_b} = 12'hFFF; // 白色棒球
        end else if (in_aim_d) begin
            {vga_r, vga_g, vga_b} = 12'hF00; // 紅色準心
        end else if (in_zone_d) begin
            {vga_r, vga_g, vga_b} = 12'hFFF; // 白色好球帶框（若背景圖已自帶可刪掉）
        end else begin
            {vga_r, vga_g, vga_b} = bg_rgb;  // BRAM 背景圖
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

    localparam integer CLK_DIV    = 500;    // half period: 100 kHz SCLK
    localparam integer IDLE_TICKS = 10000;  // 100 us between frames
    localparam integer CS_DELAY   = 1500;   // 15 us after CS falls
    localparam integer BYTE_DELAY = 1000;   // 10 us between bytes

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
    logic [11:0] y_acc;                     // 8.4 fixed point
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