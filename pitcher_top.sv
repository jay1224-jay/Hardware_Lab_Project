`timescale 1ns / 1ps

module pitcher_top (
    input  logic       clk,        // 100MHz (W5)
    input  logic       rst,        // Reset

    // Pmod JSTK 搖桿
    input  logic       JSTK_MISO,
    output logic       JSTK_MOSI,
    output logic       JSTK_SCLK,
    output logic       JSTK_CS,

    // VGA 輸出
    output logic       hsync,
    output logic       vsync,
    output logic [3:0] vgaRed,
    output logic [3:0] vgaGreen,
    output logic [3:0] vgaBlue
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

    // 按鍵正緣偵測，避免按住一次跳過好幾個狀態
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

    // 單板測試先用 vga_render 的 hit_pulse / miss_pulse 模擬回傳結果
    logic hit_pulse, miss_pulse;
    assign rx_start = hit_pulse || miss_pulse;
    assign rx_data  = hit_pulse ? {6'd0, 3'd3, 3'd4} : // 擊中：暫定 1B (RESULT_1B=3)
                                  {6'd0, 3'd1, 3'd4};  // 揮空：暫定 STRIKE (RESULT_STRIKE=1)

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
    // 4. VGA 時序控制 (vga_controller.sv)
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
    // 5. VGA 畫面渲染 (vga_render.sv)
    // ==========================================
    // 單板測試：把 hit_pulse 鎖存成 scene2，讓打到球後會切到飛球畫面
    logic scene2;
    always_ff @(posedge pclk) begin
        if (rst)            scene2 <= 1'b0;
        else if (hit_pulse) scene2 <= 1'b1;
    end

    // 把 pitcher 輸出的 32x32 座標 (aim_x, aim_y) 轉成 vga_render 預期的位置範圍 (80~159, 132~211)
    logic [8:0] render_x;
    logic [7:0] render_y;
    assign render_x = 9'd80  + {4'd0, aim_x};
    assign render_y = 8'd132 + {3'd0, aim_y};

    vga_render u_vga_render (
        .pclk        (pclk),
        .reset       (rst),
        .valid       (valid),
        .h_cnt       (h_cnt),
        .v_cnt       (v_cnt),
        .image_x     (render_x),
        .image_y     (render_y),
        .scene2      (scene2),
        .swing_pulse (enter),
        .bat_hollow  (1'b0),
        .hit_pulse   (hit_pulse),
        .miss_pulse  (miss_pulse),
        .vga_r       (vgaRed),
        .vga_g       (vgaGreen),
        .vga_b       (vgaBlue)
    );

endmodule