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