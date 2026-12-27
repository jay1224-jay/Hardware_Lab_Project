`timescale 1ns / 1ps

module top_pitch_vga (
    input  logic        clk,        // 100MHz (W5)
    input  logic        rst,        // Reset

    // Pmod JSTK 搖桿 SPI 腳位
    input  logic        JSTK_MISO,
    output logic        JSTK_MOSI,
    output logic        JSTK_SCLK,
    output logic        JSTK_CS,

    // Debug LED
    output logic [15:0] LED,

    // VGA 輸出
    output logic        hsync,
    output logic        vsync,
    output logic [3:0]  vga_r,
    output logic [3:0]  vga_g,
    output logic [3:0]  vga_b
);
    // 1. 除頻 100MHz -> 25MHz（不接 rst，避免按下 reset 後下游收不到時脈）
    logic [1:0] div_cnt = 2'd0;
    logic       clk_25m;
    always_ff @(posedge clk) begin
        div_cnt <= div_cnt + 2'd1;
    end
    assign clk_25m = div_cnt[1];

    // 2. 搖桿模組 (沿用專案原本的 joystick.sv)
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

    // 死區判斷（避免搖桿中心雜訊誤觸）
    logic up, down, left, right, enter;
    assign up    = (jstk_y_axis < 8'd116);
    assign down  = (jstk_y_axis > 8'd140);
    assign left  = (jstk_x_axis > 10'd552);
    assign right = (jstk_x_axis < 10'd472);

    // 板機鍵除彈跳與上升沿偵測（在 25MHz 域進行，與 pitcher_test 同域）
    logic btn_meta, btn_sync, btn_debounced, btn_prev;
    logic [18:0] btn_count;
    localparam integer BTN_DEBOUNCE_CYCLES = 250_000; // 25MHz 下約 10ms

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

    // 3. VGA 時序控制（同時提供 60Hz 的 frame_tick）
    logic       video_on, frame_tick;
    logic [9:0] px, py;

    vga_sync u_vga (
        .clk_25m    (clk_25m),
        .rst        (rst),
        .hsync      (hsync),
        .vsync      (vsync),
        .video_on   (video_on),
        .px         (px),
        .py         (py),
        .frame_tick (frame_tick)
    );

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
    input  logic        tick_60hz,    // 60Hz 更新脈衝

    // 搖桿輸入（由 top 的 joystick + dead zone + debounce 產生）
    input  logic        up,
    input  logic        down,
    input  logic        left,
    input  logic        right,
    input  logic        enter,        // 搖桿板機鍵（上升沿脈衝）

    input  logic        pitch_done,   // 來自 trajectory_test

    output logic [1:0]  pitch_type,
    output logic [4:0]  aim_x,
    output logic [4:0]  aim_y,
    output logic        pitch_start,  // 通知 trajectory_test 開始投球
    // debug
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
                // 1. 推搖桿方向選擇球種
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

                // 2. 推搖桿移動準心，按板機鍵確認投球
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

                // 3. 發出投球啟動訊號
                STATE_SEND: begin
                    LED[3:0]    <= 4'b0100;
                    pitch_start <= 1'b1;
                    done_seen   <= 1'b0;
                    state       <= STATE_WAIT;
                end

                // 4. 等待球飛完後自動回到選球種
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
    input  logic               frame_tick,   // 每幀拉高 1 個 clock (60Hz)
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
    parameter integer PITCH_FRAMES = 64; // 64 幀約 1.07 秒

    // 出手點：投手後方視角，右手位於畫面偏右下
    parameter signed [10:0] PITCH_START_X = 11'sd480;
    parameter signed [10:0] PITCH_START_Y = 11'sd420;

    // 好球帶中心點（中上）
    localparam signed [10:0] ZONE_CX = 11'sd320;
    localparam signed [10:0] ZONE_CY = 11'sd150;

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1;
    localparam logic [1:0] PITCH_SPLIT  = 2'd2;
    localparam logic [1:0] PITCH_SINKER = 2'd3;

    logic [6:0]         frame_cnt;
    logic signed [10:0] target_x, target_y;
    logic [1:0]         cur_pitch_type;

    logic signed [10:0] break_x, break_y;
    logic signed [15:0] arc_factor;
    logic signed [18:0] dx, dy;

    always_comb begin
        // aim_x, aim_y (0~31) 映射到縮小後的好球帶準心，每格 4 pixel
        target_x = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
        target_y = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);

        // 弧線因子：起點與終點皆為 0，中段最大為 1024
        arc_factor = $signed({1'b0, frame_cnt}) * $signed(7'd64 - frame_cnt);

        break_x = 11'sd0;
        break_y = 11'sd0;
        case (cur_pitch_type)
            PITCH_4SEAM: begin
                // 直球：筆直往前
                break_x = 11'sd0;
                break_y = 11'sd0;
            end
            PITCH_CURVE: begin
                // 曲球：往左下弧線彎曲，終點進準心
                break_x = -(arc_factor >>> 4);
                break_y =  (arc_factor >>> 5);
            end
            PITCH_SPLIT: begin
                // 指叉球：往下弧線墜落，終點進準心
                break_x = 11'sd0;
                break_y =  (arc_factor >>> 4);
            end
            PITCH_SINKER: begin
                // 伸卡球：往右下弧線彎曲，終點進準心
                break_x =  (arc_factor >>> 4);
                break_y =  (arc_factor >>> 5);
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
            ball_r         <= 6'd20;
            pitch_active   <= 1'b0;
            pitch_done     <= 1'b0;
            cur_pitch_type <= PITCH_4SEAM;
        end else begin
            pitch_done <= 1'b0;

            if (pitch_start && !pitch_active) begin
                pitch_active   <= 1'b1;
                frame_cnt      <= 7'd0;
                cur_pitch_type <= pitch_type;
                ball_x         <= PITCH_START_X;
                ball_y         <= PITCH_START_Y;
                ball_r         <= 6'd20;
            end else if (pitch_active && frame_tick) begin
                if (frame_cnt < PITCH_FRAMES) begin
                    frame_cnt <= frame_cnt + 7'd1;
                    ball_x    <= PITCH_START_X + dx[10:0] + break_x;
                    ball_y    <= PITCH_START_Y + dy[10:0] + break_y;
                    ball_r    <= 6'd20 - (frame_cnt >> 2);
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
    localparam signed [10:0] ZONE_CX = 11'sd320;
    localparam signed [10:0] ZONE_CY = 11'sd150;

    // 準心畫面座標
    logic signed [10:0] aim_px, aim_py;
    assign aim_px = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
    assign aim_py = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);

    // 球體判斷
    logic signed [11:0] dx, dy;
    logic [23:0]        dist_sq, r_sq;
    logic               in_ball;
    assign dx      = $signed({1'b0, px}) - ball_x;
    assign dy      = $signed({1'b0, py}) - ball_y;
    assign dist_sq = dx * dx + dy * dy;
    assign r_sq    = ball_r * ball_r;
    assign in_ball = pitch_active && (dist_sq <= r_sq);

    // 準心十字判斷
    logic in_aim;
    assign in_aim = ((py == aim_py[9:0]) && (px >= aim_px - 4) && (px <= aim_px + 4)) ||
                    ((px == aim_px[9:0]) && (py >= aim_py - 4) && (py <= aim_py + 4));

    // 好球帶框（x: 270~370, y: 90~210）
    logic in_zone;
    assign in_zone = (
        ((px == 10'd270 || px == 10'd370) && (py >= 10'd90 && py <= 10'd210)) ||
        ((py == 10'd90  || py == 10'd210) && (px >= 10'd270 && px <= 10'd370))
    );

    always_comb begin
        if (!video_on) begin
            {vga_r, vga_g, vga_b} = 12'h000;
        end else if (in_ball) begin
            {vga_r, vga_g, vga_b} = 12'hFFF; // 白色棒球
        end else if (in_aim) begin
            {vga_r, vga_g, vga_b} = 12'hF00; // 紅色準心
        end else if (in_zone) begin
            {vga_r, vga_g, vga_b} = 12'hFF0; // 黃色好球帶
        end else begin
            {vga_r, vga_g, vga_b} = 12'h141; // 草地深綠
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

    // Legacy Pmod JSTK, SPI mode 0, five bytes per frame:
    // X low, X high, Y low, Y high, buttons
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
    // The joystick position is the bat's top-left corner in half-scale units.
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
                    // Rising edge: sample MISO
                    sclk      <= 1'b1;
                    shift_reg <= {shift_reg[6:0], miso};
                end else begin
                    // Falling edge completes one bit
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

    assign mosi       = 1'b0;   // LEDs are not controlled
    assign y_filtered = y_acc[11:4];
    assign x_axis     = x_raw;
    assign y_axis     = y_filtered;

    // Smooth vertical noise
    always_ff @(posedge clk) begin
        if (reset)
            y_acc <= 12'd2048;
        else if (frame_ready)
            y_acc <= y_acc - (y_acc >> 4) + y_raw[9:2];
    end

    always_comb begin
        // Convert stick displacement from center into persistent movement.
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