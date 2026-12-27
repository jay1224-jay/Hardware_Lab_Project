`timescale 1ns / 1ps

module vga_render_pitch_legacy (
    input  logic               pclk,
    input  logic               reset,
    input  logic               valid,
    input  logic        [9:0]  h_cnt,
    input  logic        [9:0]  v_cnt,

    // --- 來自 pitcher.sv 的狀態與 UI ---
    input  logic        [2:0]  UI_state,     // 0:TYPE, 1:AIM, 2:CIRCLE, 3:SEND, 4:WAIT, 5:UPDATE, 6:SHOW
    input  logic        [4:0]  aim_x,        // 0~31
    input  logic        [4:0]  aim_y,        // 0~31
    input  logic        [3:0]  circle_val,   // 縮圈：15最大、0最小

    // --- 來自 trajectory.sv 的即時軌跡 ---
    input  logic               ball_active,  // 1 = 球正在空中
    input  logic signed [10:0] ball_x,       // 球心 X
    input  logic signed [10:0] ball_y,       // 球心 Y
    input  logic        [5:0]  ball_r,       // 動態半徑

    // --- VGA 輸出 (12-bit RGB) ---
    output logic        [3:0]  vga_r,
    output logic        [3:0]  vga_g,
    output logic        [3:0]  vga_b
);

    // =========================================================
    // 1. 畫面座標常數 (對齊 trajectory.sv 的好球帶範圍)
    // =========================================================
    localparam [9:0] SZ_X0     = 10'd256; // 好球帶左上角 X (對應 aim_x 0~31 * 4)
    localparam [9:0] SZ_Y0     = 10'd176; // 好球帶左上角 Y (對應 aim_y 0~31 * 4)
    localparam [9:0] SZ_SIZE   = 10'd128; // 32 * 4 = 128
    localparam [9:0] SZ_BORDER = 10'd2;

    // 狀態常數
    localparam [2:0] STATE_AIM    = 3'd1;
    localparam [2:0] STATE_CIRCLE = 3'd2;

    // =========================================================
    // 2. 幾何圖形判定 (好球帶、準心、縮圈、動態白球)
    // =========================================================
    // 好球帶外框
    logic in_sz, sz_border;
    assign in_sz = (h_cnt >= SZ_X0) && (h_cnt < SZ_X0 + SZ_SIZE) &&
                   (v_cnt >= SZ_Y0) && (v_cnt < SZ_Y0 + SZ_SIZE);
    assign sz_border = in_sz &&
                       ((h_cnt < SZ_X0 + SZ_BORDER) || (h_cnt >= SZ_X0 + SZ_SIZE - SZ_BORDER) ||
                        (v_cnt < SZ_Y0 + SZ_BORDER) || (v_cnt >= SZ_Y0 + SZ_SIZE - SZ_BORDER));

    // 準心實際座標 (aim_x/y: 0~31 -> *4)
    logic [9:0] aim_px, aim_py;
    assign aim_px = SZ_X0 + {3'd0, aim_x, 2'b00};
    assign aim_py = SZ_Y0 + {3'd0, aim_y, 2'b00};

    // 紅色十字準心 (STATE_AIM 與 STATE_CIRCLE 顯示)
    logic in_aim;
    assign in_aim = (UI_state == STATE_AIM || UI_state == STATE_CIRCLE) &&
                    ((h_cnt >= aim_px - 10'd4 && h_cnt <= aim_px + 10'd4 && v_cnt == aim_py) ||
                     (v_cnt >= aim_py - 10'd4 && v_cnt <= aim_py + 10'd4 && h_cnt == aim_px));

    // 青色縮圈圓環 (只在 STATE_CIRCLE 顯示，半徑隨 circle_val 由大變小)
    logic signed [11:0] c_dx, c_dy;
    logic [23:0]        c_dist2;
    logic [7:0]         c_r, c_r_in;
    logic               in_circle;
    assign c_dx      = $signed({2'b00, h_cnt}) - $signed({2'b00, aim_px});
    assign c_dy      = $signed({2'b00, v_cnt}) - $signed({2'b00, aim_py});
    assign c_dist2   = c_dx * c_dx + c_dy * c_dy;
    assign c_r       = {3'd0, circle_val, 1'b0} + 8'd6; // 半徑 6 ~ 36 px
    assign c_r_in    = (c_r > 8'd2) ? (c_r - 8'd2) : 8'd0;
    assign in_circle = (UI_state == STATE_CIRCLE) &&
                       (c_dist2 <= c_r * c_r) && (c_dist2 >= c_r_in * c_r_in);

    // 飛行中的白球 (直接吃 trajectory 的 ball_x, ball_y, ball_r)
    logic signed [11:0] b_dx, b_dy;
    logic [23:0]        b_dist2;
    logic [11:0]        b_r2;
    logic               in_ball;
    assign b_dx    = $signed({2'b00, h_cnt}) - $signed({ball_x[10], ball_x});
    assign b_dy    = $signed({2'b00, v_cnt}) - $signed({ball_y[10], ball_y});
    assign b_dist2 = b_dx * b_dx + b_dy * b_dy;
    assign b_r2    = ball_r * ball_r;
    assign in_ball = valid && ball_active && (b_dist2 <= b_r2);

    // =========================================================
    // 3. 極簡夜空 + 高全壘打牆 + 球場背景
    // =========================================================
    logic [3:0] bg_r, bg_g, bg_b;
    always_comb begin
        if (v_cnt < 10'd90) begin
            // 夜空 (深藍黑)
            bg_r = 4'h0; bg_g = 4'h1; bg_b = 4'h2;
        end else if (v_cnt < 10'd180) begin
            // 高全壘打牆 (深綠)
            bg_r = 4'h1; bg_g = 4'h3; bg_b = 4'h2;
        end else if (v_cnt < 10'd184) begin
            // 全壘打牆邊線
            bg_r = 4'hC; bg_g = 4'hB; bg_b = 4'h4;
        end else if (v_cnt < 10'd330) begin
            // 草地條紋
            if (v_cnt[5]) begin
                bg_r = 4'h2; bg_g = 4'h7; bg_b = 4'h2;
            end else begin
                bg_r = 4'h2; bg_g = 4'h6; bg_b = 4'h2;
            end
        end else begin
            // 紅土
            bg_r = 4'h8; bg_g = 4'h5; bg_b = 4'h3;
        end
    end

    // =========================================================
    // 4. 圖層疊加輸出 (球 > 縮圈 > 準心 > 好球帶框 > 背景)
    // =========================================================
    always_comb begin
        if (!valid) begin
            vga_r = 4'h0; vga_g = 4'h0; vga_b = 4'h0;
        end else if (in_ball) begin
            vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF; // 白色棒球
        end else if (in_circle) begin
            vga_r = 4'h0; vga_g = 4'hF; vga_b = 4'hF; // 青色縮圈
        end else if (in_aim) begin
            vga_r = 4'hF; vga_g = 4'h0; vga_b = 4'h0; // 紅色準心
        end else if (sz_border) begin
            vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF; // 白色好球帶框
        end else begin
            vga_r = bg_r; vga_g = bg_g; vga_b = bg_b;
        end
    end

endmodule