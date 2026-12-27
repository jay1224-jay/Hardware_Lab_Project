`timescale 1ns / 1ps

module pitcher_top (
    input  logic       clk,        // 100MHz (W5)
    input  logic       rst,        // Reset (sw[15] R2)

    // Pmod JSTK 搖桿 SPI 腳位
    input  logic       JSTK_MISO,
    output logic       JSTK_MOSI,
    output logic       JSTK_SCLK,
    output logic       JSTK_CS,

    // VGA 輸出
    output logic       hsync,
    output logic       vsync,
    output logic [3:0] vgaRed,
    output logic [3:0] vgaGreen,
    output logic [3:0] vgaBlue,
    output logic [3:0] LED
);

    // ==========================================
    // 1. 產生 25MHz pclk 與 60Hz tick
    // ==========================================
    logic [1:0] clk_div;
    logic       pclk;
    always_ff @(posedge clk) begin
        if (rst) clk_div <= 2'd0;
        else     clk_div <= clk_div + 2'd1;
    end
    assign pclk = clk_div[1]; // 100MHz / 4 = 25MHz

    logic [20:0] tick_cnt;
    logic        tick_60hz;
    always_ff @(posedge clk) begin
        if (rst) begin
            tick_cnt  <= 21'd0;
            tick_60hz <= 1'b0;
        end else if (tick_cnt == 21'd1_666_666) begin
            tick_cnt  <= 21'd0;
            tick_60hz <= 1'b1;
        end else begin
            tick_cnt  <= tick_cnt + 21'd1;
            tick_60hz <= 1'b0;
        end
    end

    // ==========================================
    // 2. 搖桿模組 (joystick.sv)
    // ==========================================
    logic [8:0] jstk_x;
    logic [7:0] jstk_y;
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
        .buttons    (jstk_btn)
    );

    // 轉成 pitcher 需要的方向訊號 (中心 X=120, Y=172，死區 ±10)
    logic up, down, left, right, enter;
    assign up    = (jstk_y < 8'd162);
    assign down  = (jstk_y > 8'd182);
    assign left  = (jstk_x < 9'd110);
    assign right = (jstk_x > 9'd130);

    // 按鍵正緣偵測，避免按住一次跳過多個狀態
    logic btn_prev;
    always_ff @(posedge clk) begin
        if (rst) btn_prev <= 1'b0;
        else     btn_prev <= jstk_btn[0];
    end
    assign enter = jstk_btn[0] && !btn_prev;

    // ==========================================
    // 3. 投手邏輯 (pitcher.sv)
    // ==========================================
    logic        tx_start;
    logic [11:0] tx_data;
    logic        rx_start;
    logic [11:0] rx_data;
    logic [2:0]  UI_state;
    logic [1:0]  pitch_type;
    logic [4:0]  aim_x, aim_y;
    logic [3:0]  circle_val;
    logic [2:0]  accuracy_val;
    logic [1:0]  balls, strikes, outs;
    logic [2:0]  bases;
    logic [3:0]  score;
    logic [2:0]  result, zone;
    logic        half_inning_end;

    pitcher u_pitcher (
        .clk             (clk),
        .rst             (rst),
        .tick_60hz       (tick_60hz),
        .enable          (1'b1),
        .up              (up),
        .down            (down),
        .left            (left),
        .right           (right),
        .enter           (enter),
        .tx_busy         (1'b0),
        .tx_start        (tx_start),
        .tx_data         (tx_data),
        .rx_start        (rx_start),
        .rx_data         (rx_data),
        .UI_state        (UI_state),
        .pitch_type      (pitch_type),
        .aim_x           (aim_x),
        .aim_y           (aim_y),
        .circle_val      (circle_val),
        .accuracy_val    (accuracy_val),
        .balls           (balls),
        .strikes         (strikes),
        .outs            (outs),
        .bases           (bases),
        .score           (score),
        .result          (result),
        .zone            (zone),
        .half_inning_end (half_inning_end)
    );

    // ==========================================
    // 4. 投球軌跡運算 (trajectory.sv)
    // ==========================================
    // 當 pitcher 進入 STATE_WAIT (3'd4) 時發出 1-cycle pitch_start 脈衝
    logic [2:0] prev_state;
    always_ff @(posedge clk) begin
        if (rst) prev_state <= 3'd0;
        else     prev_state <= UI_state;
    end
    logic pitch_start;
    assign pitch_start = (UI_state == 3'd4) && (prev_state != 3'd4);

    // 投球飛行狀態
    logic pitch_active, pitch_done, fly_done;
    always_ff @(posedge clk) begin
        if (rst || pitch_done) pitch_active <= 1'b0;
        else if (pitch_start)  pitch_active <= 1'b1;
    end

    logic signed [10:0] ball_x, ball_y;
    logic        [5:0]  ball_r, pitch_t;

    trajectory u_trajectory (
        .clk          (clk),
        .rst          (rst),
        .tick_60hz    (tick_60hz),
        .is_pitcher   (1'b1),        // 投手視角：球由大變小
        .pitch_active (pitch_active),
        .pitch_start  (pitch_start),
        .hit_active   (1'b0),        // 單板測試先測投球
        .hit_start    (1'b0),
        .pitch_type   (pitch_type),
        .aim_x        (aim_x),
        .aim_y        (aim_y),
        .zone         (zone),
        .ball_x       (ball_x),
        .ball_y       (ball_y),
        .ball_r       (ball_r),
        .pitch_t      (pitch_t),
        .pitch_done   (pitch_done),
        .fly_done     (fly_done)
    );

    // 單板測試：球到本壘板 (pitch_done) 就模擬回傳好球 (RESULT_STRIKE=1)
    assign rx_start = pitch_done;
    assign rx_data  = {6'd0, 3'd1, 3'd4};

    // ==========================================
    // 5. VGA 時序控制 (vga_controller.sv)
    // ==========================================
    logic       valid;
    logic [9:0] h_cnt, v_cnt;

    vga_controller u_vga_controller (
        .pclk  (pclk),
        .reset (rst),
        .hsync (hsync),
        .vsync (vsync),
        .valid (valid),
        .h_cnt (h_cnt),
        .v_cnt (v_cnt)
    );

    // ==========================================
    // 6. VGA 畫面渲染 (純淨無 BRAM 版 vga_render.sv)
    // ==========================================
    vga_render_pitch u_vga_render (
        .pclk        (pclk),
        .reset       (rst),
        .valid       (valid),
        .h_cnt       (h_cnt),
        .v_cnt       (v_cnt),
        .UI_state    (UI_state),
        .aim_x       (aim_x),
        .aim_y       (aim_y),
        .circle_val  (circle_val),
        .ball_active (pitch_active),
        .ball_x      (ball_x),
        .ball_y      (ball_y),
        .ball_r      (ball_r),
        .vga_r       (vgaRed),
        .vga_g       (vgaGreen),
        .vga_b       (vgaBlue)
    );

    always_comb begin
        LED[0] = image_y_sync < 8'd164;
        LED[1] = image_x_sync < 9'd112;
        LED[2] = image_x_sync > 9'd128;
        LED[3] = image_y_sync > 8'd180;
    end

endmodule