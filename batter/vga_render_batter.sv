module vga_render #(
    parameter logic [191:0] BAT_UI_PALETTE = {
        12'h001, 12'h012, 12'h112, 12'h131, 12'h132, 12'h134, 12'h142, 12'h333,
        12'h853, 12'hA64, 12'h784, 12'hB74, 12'hC75, 12'h794, 12'h9A6, 12'hEED
    }
) (
    input logic pclk, 
    input logic reset, 
    input logic valid, 
    input logic [9:0] h_cnt, 
    input logic [9:0] v_cnt,
    input logic [9:0] ball_x, 
    input logic [9:0] ball_y, 
    input logic [10:0] pitch_time_ms,
    input logic [8:0] image_x, 
    input logic [7:0] image_y, 
    input logic [4:0] aim_x, 
    input logic [4:0] aim_y,
    input logic scene2, 
    input logic debug_mode, 
    input logic swing_pulse, 
    input logic bat_hollow,
    input logic [3:0] away_score, 
    input logic [3:0] home_score,
    input logic [1:0] balls, 
    input logic [1:0] strikes, 
    input logic [1:0] outs, 
    input logic [2:0] bases,
    input logic in_title_screen, 
    input logic game_over, 
    input logic [1:0] game_result,
    input logic show_btnL_prompt,
    output logic hit_pulse, 
    output logic miss_pulse, 
    output logic [2:0] hit_dir_out, 
    output logic [1:0] hit_type_out,
    output logic [3:0] vga_r, 
    output logic [3:0] vga_g, 
    output logic [3:0] vga_b
);
    localparam integer CANVAS_W = 640, CANVAS_H = 480, HIT_IMAGE_W = 200, HIT_IMAGE_H = 150, IMAGE_W = 150, BAT_BITMAP_H = 15;
    localparam integer IMAGE_H = (BAT_BITMAP_H * 5 + 3) / 4, HITTABLE_PERCENT = 60, HITTABLE_WIDTH = (IMAGE_W * HITTABLE_PERCENT) / 100;
    localparam integer ZONE_CENTER_X = 314, ZONE_CENTER_Y = 255, ZONE_SIZE = 110, ZONE_BORDER = 4, BALL_RADIUS = 6, BALL_HIT_START_Y = 390;

    logic [9:0] canvas_x, object_x, ball_dx, ball_dy, ball_center_x, ball_center_y, flight_start_x, flight_start_y, flight_end_x, flight_end_y, flight_x_delta, flight_ball_x, flight_ball_y;
    logic [8:0] canvas_y, object_y, flight_curve_height;
    logic [11:0] bat_addr, bat_pixel, background_color, sb_rgb, wall_zone_rgb, result_text_rgb, gameover_rgb, sb_rgb_q, wall_zone_rgb_q, result_text_rgb_q, gameover_rgb_q;
    logic [14:0] hit_image_addr; logic [11:0] hit_image_pixel; logic [18:0] background_addr; logic [3:0] background_index;
    logic [4:0] ball_radius; logic [7:0] ball_progress = 8'd0;
    logic [20:0] ball_distance_squared; logic [9:0] ball_radius_squared;
    logic [17:0] flight_x_product; logic signed [19:0] flight_y_product; logic [11:0] ball_shrink_product; logic [15:0] ball_curve_product;
    logic signed [10:0] flight_y_delta, flight_y_linear, flight_y_value;
    logic [2:0] hit_direction, flight_direction; logic [1:0] hit_type, flight_type;
    logic in_canvas, in_ball, in_hit_image, zone_border, in_object, in_wall_zone, in_result_text, in_btnL_prompt, in_gameover_text, in_title_text, in_sb, is_hit_result, frame_end;
    logic background_valid_q, hit_image_q, zone_border_q, in_ball_q, in_object_q, bat_hollow_q, in_wall_zone_q, in_result_text_q, in_btnL_prompt_q, in_gameover_text_q, in_title_text_q, in_title_screen_q, in_sb_q;

    assign hit_dir_out = hit_direction; assign hit_type_out = hit_type;
    assign frame_end = valid && (h_cnt == CANVAS_W - 1) && (v_cnt == CANVAS_H - 1);
    assign is_hit_result = (flight_direction == 3'd1) || (flight_direction == 3'd2) || (flight_direction == 3'd3);

    function automatic logic [4:0] font_row(input logic [7:0] ch, input logic [2:0] row);
        case (ch)
            "0":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10011;3:font_row=5'b10101;4:font_row=5'b11001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "1":case(row)0:font_row=5'b00100;1:font_row=5'b01100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "2":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b00001;3:font_row=5'b00110;4:font_row=5'b01000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "3":case(row)0:font_row=5'b11110;1:font_row=5'b00001;2:font_row=5'b00001;3:font_row=5'b01110;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "4":case(row)0:font_row=5'b00010;1:font_row=5'b00110;2:font_row=5'b01010;3:font_row=5'b10010;4:font_row=5'b11111;5:font_row=5'b00010;6:font_row=5'b00010;default:font_row=5'b00000;endcase
            "5":case(row)0:font_row=5'b11111;1:font_row=5'b10000;2:font_row=5'b11110;3:font_row=5'b00001;4:font_row=5'b00001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "6":case(row)0:font_row=5'b01110;1:font_row=5'b10000;2:font_row=5'b11110;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "7":case(row)0:font_row=5'b11111;1:font_row=5'b00001;2:font_row=5'b00010;3:font_row=5'b00100;4:font_row=5'b01000;5:font_row=5'b01000;6:font_row=5'b01000;default:font_row=5'b00000;endcase
            "8":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b01110;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "9":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b01111;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            ".":case(row)6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "A":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11111;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "B":case(row)0:font_row=5'b11110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11110;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "E":case(row)0:font_row=5'b11111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b11110;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "F":case(row)0:font_row=5'b11111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b11110;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b10000;default:font_row=5'b00000;endcase
            "H":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11111;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "I":case(row)0:font_row=5'b01110;1:font_row=5'b00100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "L":case(row)0:font_row=5'b10000;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b10000;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "M":case(row)0:font_row=5'b10001;1:font_row=5'b11011;2:font_row=5'b10101;3:font_row=5'b10101;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "N":case(row)0:font_row=5'b10001;1:font_row=5'b11001;2:font_row=5'b10101;3:font_row=5'b10011;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "O":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "S":case(row)0:font_row=5'b01111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b01110;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "T":case(row)0:font_row=5'b11111;1:font_row=5'b00100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "U":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "V":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b01010;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "W":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10101;4:font_row=5'b10101;5:font_row=5'b11011;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "Y":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b01010;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            default:font_row=5'b00000;
        endcase
    endfunction

    blk_mem_bat_ui batter_background (.clka(pclk), .wea(1'b0), .addra(background_addr), .dina(4'd0), .douta(background_index));
    blk_mem_bat    batter_image      (.clka(pclk), .wea(1'b0), .addra(bat_addr),        .dina(12'h000), .douta(bat_pixel));
    blk_mem_bat_hit hit_background   (.clka(pclk), .wea(1'b0), .addra(hit_image_addr),  .dina(12'h000), .douta(hit_image_pixel));

    always_comb begin
        canvas_x = h_cnt; canvas_y = v_cnt[8:0]; in_canvas = (canvas_x < CANVAS_W) && (canvas_y < CANVAS_H);
        object_x = {image_x, 1'b0}; object_y = {image_y, 1'b0}; background_addr = (canvas_y * 19'd640) + canvas_x;
        in_hit_image = scene2 && valid && in_canvas;
        hit_image_addr = in_hit_image ? (((canvas_y * HIT_IMAGE_H) / CANVAS_H) * HIT_IMAGE_W + ((canvas_x * HIT_IMAGE_W) / CANVAS_W)) : 15'd0;
        bat_addr = ((canvas_x >= object_x) && (canvas_x < object_x + IMAGE_W) && (canvas_y >= object_y) && (canvas_y < object_y + IMAGE_H)) ?
                   ((((canvas_y - object_y) * BAT_BITMAP_H) / IMAGE_H) * IMAGE_W + (IMAGE_W - 1 - canvas_x + object_x)) : 12'd0;
        zone_border = (canvas_x >= ZONE_CENTER_X - ZONE_SIZE/2) && (canvas_x < ZONE_CENTER_X + ZONE_SIZE/2) &&
                      (canvas_y >= ZONE_CENTER_Y - ZONE_SIZE/2) && (canvas_y < ZONE_CENTER_Y + ZONE_SIZE/2) &&
                      ((canvas_x < ZONE_CENTER_X - ZONE_SIZE/2 + ZONE_BORDER) || (canvas_x >= ZONE_CENTER_X + ZONE_SIZE/2 - ZONE_BORDER) ||
                       (canvas_y < ZONE_CENTER_Y - ZONE_SIZE/2 + ZONE_BORDER) || (canvas_y >= ZONE_CENTER_Y + ZONE_SIZE/2 - ZONE_BORDER));

        ball_curve_product = {8'd0, ball_progress} * {8'd0, (8'd255 - ball_progress)};
        ball_shrink_product = {4'd0, ball_progress} * 4'd9;
        case (flight_direction)
            3'd0: flight_end_x = 10'd64; 3'd1: flight_end_x = 10'd192; 3'd2: flight_end_x = 10'd320;
            3'd3: flight_end_x = 10'd448; 3'd4: flight_end_x = 10'd576; default: flight_end_x = 10'd320;
        endcase
        case (flight_type)
            2'd0: begin flight_end_y = 10'd300; flight_curve_height = ball_curve_product[14:10]; end
            2'd2: begin flight_end_y = 10'd170; flight_curve_height = ball_curve_product[14:6];  end
            default: begin flight_end_y = 10'd220; flight_curve_height = ball_curve_product[14:7]; end
        endcase
        flight_x_delta = (flight_end_x >= flight_start_x) ? (flight_end_x - flight_start_x) : (flight_start_x - flight_end_x);
        flight_x_product = {10'd0, ball_progress} * {8'd0, flight_x_delta};
        flight_y_delta = $signed({1'b0, flight_end_y}) - $signed({1'b0, flight_start_y});
        flight_y_product = $signed({{9{flight_y_delta[10]}}, flight_y_delta}) * $signed({12'd0, ball_progress});
        flight_y_linear = $signed({1'b0, flight_start_y}) + (flight_y_product >>> 8);
        flight_y_value = flight_y_linear - $signed({2'd0, flight_curve_height});
        flight_ball_x = (ball_progress == 8'hFF) ? flight_end_x : ((flight_end_x >= flight_start_x) ? (flight_start_x + flight_x_product[17:8]) : (flight_start_x - flight_x_product[17:8]));
        flight_ball_y = (ball_progress == 8'hFF) ? flight_end_y : flight_y_value[9:0];
        ball_center_x = scene2 ? flight_ball_x : ball_x; ball_center_y = scene2 ? flight_ball_y : ball_y;

        if (scene2) ball_radius = 5'd14 - ball_shrink_product[11:8];
        else if (pitch_time_ms >= 11'd1000) ball_radius = 5'd14;
        else if (pitch_time_ms >= 11'd875) ball_radius = 5'd13;
        else if (pitch_time_ms >= 11'd750) ball_radius = 5'd12;
        else if (pitch_time_ms >= 11'd625) ball_radius = 5'd11;
        else if (pitch_time_ms >= 11'd500) ball_radius = 5'd10;
        else if (pitch_time_ms >= 11'd375) ball_radius = 5'd9;
        else if (pitch_time_ms >= 11'd250) ball_radius = 5'd8;
        else if (pitch_time_ms >= 11'd125) ball_radius = 5'd7;
        else ball_radius = BALL_RADIUS;

        ball_dx = (canvas_x >= ball_center_x) ? canvas_x - ball_center_x : ball_center_x - canvas_x;
        ball_dy = (canvas_y >= ball_center_y) ? canvas_y - ball_center_y : ball_center_y - canvas_y;
        ball_distance_squared = ({11'd0, ball_dx} * {11'd0, ball_dx}) + ({11'd0, ball_dy} * {11'd0, ball_dy});
        ball_radius_squared   = {5'd0, ball_radius} * {5'd0, ball_radius};

        in_ball = valid && (scene2 || (pitch_time_ms != 0)) &&
                  (ball_dx <= {5'd0, ball_radius}) && (ball_dy <= {5'd0, ball_radius}) &&
                  (ball_distance_squared <= {11'd0, ball_radius_squared});
        in_object = (canvas_x >= object_x) && (canvas_x < object_x + IMAGE_W) && (canvas_y >= object_y) && (canvas_y < object_y + IMAGE_H);
    end

    // 封面文字："SHOHEI V.S. OHTANI"
    always_comb begin
        logic [9:0] tx, ty; logic [4:0] idx; logic [2:0] col, row; logic [7:0] ch; logic [4:0] bits;
        in_title_text = 1'b0; ch = " ";
        if (in_title_screen && valid && canvas_x >= 10'd104 && canvas_x < 10'd536 && canvas_y >= 9'd226 && canvas_y < 9'd254) begin
            tx = canvas_x - 10'd104; ty = canvas_y - 9'd226;
            idx = tx / 10'd24; col = (tx % 10'd24) >> 2; row = ty >> 2;
            if (col < 3'd5) begin
                case (idx)
                    0:ch="S";1:ch="H";2:ch="O";3:ch="H";4:ch="E";5:ch="I";6:ch=" ";
                    7:ch="V";8:ch=".";9:ch="S";10:ch=".";11:ch=" ";
                    12:ch="O";13:ch="H";14:ch="T";15:ch="A";16:ch="N";17:ch="I";default:ch=" ";
                endcase
                bits = font_row(ch, row);
                if (bits[4 - col]) in_title_text = 1'b1;
            end
        end
    end

    // 全壘打牆五格結果區
    always_comb begin
        logic [2:0] zone_idx, c_idx, c_col, c_row; logic [9:0] zx, zy; logic [7:0] wch; logic [4:0] wbits; logic is_hit_zone;
        in_wall_zone = 1'b0; wall_zone_rgb = 12'h000;
        if (scene2 && valid && !game_over && canvas_y >= 9'd165 && canvas_y < 9'd235) begin
            in_wall_zone = 1'b1; zone_idx = canvas_x / 10'd128; zx = canvas_x % 10'd128; zy = canvas_y - 9'd165;
            is_hit_zone = (zone_idx == 3'd1) || (zone_idx == 3'd2) || (zone_idx == 3'd3);
            wall_zone_rgb = (zx < 10'd2 || zx >= 10'd126 || zy < 10'd2 || zy >= 10'd68) ? 12'hFFF : (is_hit_zone ? 12'h162 : 12'h811);
            if (zx >= 10'd28 && zx < 10'd100 && zy >= 10'd21 && zy < 10'd49) begin
                c_idx = (zx - 10'd28) / 10'd24; c_col = ((zx - 10'd28) % 10'd24) >> 2; c_row = (zy - 10'd21) >> 2;
                if (c_col < 3'd5) begin
                    if (is_hit_zone) case (c_idx) 0:wch="H";1:wch="I";2:wch="T";default:wch=" "; endcase
                    else case (c_idx) 0:wch="O";1:wch="U";2:wch="T";default:wch=" "; endcase
                    wbits = font_row(wch, c_row); if (wbits[4 - c_col]) wall_zone_rgb = 12'hFFF;
                end
            end
        end
    end

    // 畫面中上方 OUT / HIT
    always_comb begin
        logic [2:0] r_idx, r_col, r_row; logic [7:0] rch; logic [4:0] rbits;
        in_result_text = 1'b0; result_text_rgb = 12'h000;
        if (scene2 && valid && !game_over && canvas_x >= 10'd284 && canvas_x < 10'd356 && canvas_y >= 9'd40 && canvas_y < 9'd68) begin
            r_idx = (canvas_x - 10'd284) / 10'd24; r_col = ((canvas_x - 10'd284) % 10'd24) >> 2; r_row = (canvas_y - 9'd40) >> 2;
            if (r_col < 3'd5) begin
                if (is_hit_result) begin case(r_idx)0:rch="H";1:rch="I";2:rch="T";default:rch=" ";endcase result_text_rgb=12'h0F0; end
                else begin case(r_idx)0:rch="O";1:rch="U";2:rch="T";default:rch=" ";endcase result_text_rgb=12'hF22; end
                rbits = font_row(rch, r_row); if (rbits[4 - r_col]) in_result_text = 1'b1;
            end
        end
    end

    // 等待按左鍵提示："BUTTON LEFT"（2 倍放大，X: 254~386, Y: 74~88）
    always_comb begin
        logic [9:0] bx, by; logic [3:0] b_idx; logic [2:0] b_col, b_row; logic [7:0] bch; logic [4:0] bbits;
        in_btnL_prompt = 1'b0; bch = " ";
        if (show_btnL_prompt && valid && canvas_x >= 10'd254 && canvas_x < 10'd386 && canvas_y >= 9'd74 && canvas_y < 9'd88) begin
            bx = canvas_x - 10'd254; by = canvas_y - 9'd74;
            b_idx = bx / 10'd12; b_col = (bx % 10'd12) >> 1; b_row = by >> 1;
            if (b_col < 3'd5) begin
                case (b_idx)
                    4'd0: bch="B"; 4'd1: bch="U"; 4'd2: bch="T"; 4'd3: bch="T";
                    4'd4: bch="O"; 4'd5: bch="N"; 4'd6: bch=" ";
                    4'd7: bch="L"; 4'd8: bch="E"; 4'd9: bch="F"; 4'd10: bch="T";
                    default: bch=" ";
                endcase
                bbits = font_row(bch, b_row);
                if (bbits[4 - b_col]) in_btnL_prompt = 1'b1;
            end
        end
    end

    // 結束大字：WIN / LOSE / TIE
    always_comb begin
        logic [9:0] gx, gy; logic [2:0] g_idx, g_col, g_row; logic [7:0] gch; logic [4:0] gbits;
        in_gameover_text = 1'b0; gameover_rgb = 12'h000; gch = " ";
        if (game_over && valid) begin
            if (game_result == 2'd2 && canvas_x >= 10'd224 && canvas_x < 10'd416 && canvas_y >= 9'd212 && canvas_y < 9'd268) begin
                gx = canvas_x - 10'd224; gy = canvas_y - 9'd212; g_idx = gx / 10'd48; g_col = (gx % 10'd48) >> 3; g_row = gy >> 3;
                if (g_col < 3'd5) begin case(g_idx)0:gch="L";1:gch="O";2:gch="S";3:gch="E";default:gch=" ";endcase gbits = font_row(gch, g_row); if (gbits[4-g_col]) begin in_gameover_text=1'b1; gameover_rgb=12'hF22; end end
            end else if ((game_result == 2'd1 || game_result == 2'd3) && canvas_x >= 10'd248 && canvas_x < 10'd392 && canvas_y >= 9'd212 && canvas_y < 9'd268) begin
                gx = canvas_x - 10'd248; gy = canvas_y - 9'd212; g_idx = gx / 10'd48; g_col = (gx % 10'd48) >> 3; g_row = gy >> 3;
                if (g_col < 3'd5) begin
                    if (game_result == 2'd1) begin case(g_idx)0:gch="W";1:gch="I";2:gch="N";default:gch=" ";endcase gameover_rgb=12'h0F0; end
                    else begin case(g_idx)0:gch="T";1:gch="I";2:gch="E";default:gch=" ";endcase gameover_rgb=12'hFF0; end
                    gbits = font_row(gch, g_row); if (gbits[4-g_col]) in_gameover_text=1'b1;
                end
            end
        end
    end

    // 右下角計分板
    always_comb begin
        logic [9:0] sx, sy, tx, ty; logic [2:0] char_idx, col_idx, row_idx; logic [7:0] ch; logic [4:0] bits;
        logic signed [10:0] bdx, bdy, ldx, ldy;
        in_sb = 1'b0; sb_rgb = 12'h000; ch = 8'h20;
        if (valid && canvas_x >= 10'd460 && canvas_x < 10'd628 && canvas_y >= 9'd400 && canvas_y < 9'd470) begin
            in_sb = 1'b1; sx = canvas_x - 10'd460; sy = canvas_y - 9'd400; sb_rgb = 12'h123;
            if (sx == 10'd0 || sx == 10'd167 || sy == 10'd0 || sy == 10'd69) sb_rgb = 12'h89A;
            else if (sy == 10'd23 || sy == 10'd46) sb_rgb = 12'h567;
            else if (sy < 10'd23 && sx < 10'd116) begin
                if (sx < 10'd6) sb_rgb = 12'h02B;
                else if (sx >= 10'd84) begin sb_rgb = 12'hFFF; if (sx>=10'd95&&sx<10'd105&&sy>=10'd5&&sy<10'd19) begin col_idx=(sx-10'd95)>>1; row_idx=(sy-10'd5)>>1; ch=8'h30+{4'd0,away_score}; bits=font_row(ch,row_idx); if(bits[4-col_idx]) sb_rgb=12'h000; end end
                else begin sb_rgb = 12'h234; if (sx>=10'd14&&sx<10'd62&&sy>=10'd5&&sy<10'd19) begin tx=sx-10'd14; ty=sy-10'd5; char_idx=tx/10'd12; col_idx=(tx%10'd12)>>1; row_idx=ty>>1; if(col_idx<5) begin case(char_idx)0:ch="A";1:ch="W";2:ch="A";3:ch="Y";default:ch=" ";endcase bits=font_row(ch,row_idx); if(bits[4-col_idx]) sb_rgb=12'hFFF; end end end
            end else if (sy > 10'd23 && sy < 10'd46 && sx < 10'd116) begin
                if (sx < 10'd6) sb_rgb = 12'h06A;
                else if (sx >= 10'd84) begin sb_rgb = 12'hFFF; if (sx>=10'd95&&sx<10'd105&&sy>=10'd28&&sy<10'd42) begin col_idx=(sx-10'd95)>>1; row_idx=(sy-10'd28)>>1; ch=8'h30+{4'd0,home_score}; bits=font_row(ch,row_idx); if(bits[4-col_idx]) sb_rgb=12'h000; end end
                else begin sb_rgb = 12'h234; if (sx>=10'd14&&sx<10'd62&&sy>=10'd28&&sy<10'd42) begin tx=sx-10'd14; ty=sy-10'd28; char_idx=tx/10'd12; col_idx=(tx%10'd12)>>1; row_idx=ty>>1; if(col_idx<5) begin case(char_idx)0:ch="H";1:ch="O";2:ch="M";3:ch="E";default:ch=" ";endcase bits=font_row(ch,row_idx); if(bits[4-col_idx]) sb_rgb=12'hFFF; end end end
            end else if (sy < 10'd46 && sx >= 10'd116) begin
                sb_rgb = 12'h112;
                bdx=$signed({1'b0,sx})-11'sd142; bdy=$signed({1'b0,sy})-11'sd14; if((bdx<0?-bdx:bdx)+(bdy<0?-bdy:bdy)<=11'sd8) sb_rgb=bases[1]?12'hF11:12'hFFF;
                bdx=$signed({1'b0,sx})-11'sd131; bdy=$signed({1'b0,sy})-11'sd25; if((bdx<0?-bdx:bdx)+(bdy<0?-bdy:bdy)<=11'sd8) sb_rgb=bases[2]?12'hF11:12'hFFF;
                bdx=$signed({1'b0,sx})-11'sd153; bdy=$signed({1'b0,sy})-11'sd25; if((bdx<0?-bdx:bdx)+(bdy<0?-bdy:bdy)<=11'sd8) sb_rgb=bases[0]?12'hF11:12'hFFF;
            end else if (sy > 10'd46) begin
                sb_rgb = 12'h112;
                if (sx>=10'd12&&sx<10'd17&&sy>=10'd54&&sy<10'd61) begin bits=font_row("B",sy-10'd54); if(bits[4-(sx-10'd12)]) sb_rgb=12'hFFF; end
                else if (sx>=10'd70&&sx<10'd75&&sy>=10'd54&&sy<10'd61) begin bits=font_row("S",sy-10'd54); if(bits[4-(sx-10'd70)]) sb_rgb=12'hFFF; end
                else if (sx>=10'd116&&sx<10'd121&&sy>=10'd54&&sy<10'd61) begin bits=font_row("O",sy-10'd54); if(bits[4-(sx-10'd116)]) sb_rgb=12'hFFF; end
                ldy=$signed({1'b0,sy})-11'sd57;
                if (ldy>=-11'sd4&&ldy<=11'sd4) begin
                    ldx=$signed({1'b0,sx})-11'sd28; if(ldx>=-11'sd4&&ldx<=11'sd4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(balls>=2'd1)?12'h0E0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd40; if(ldx>=-11'sd4&&ldx<=11'sd4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(balls>=2'd2)?12'h0E0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd52; if(ldx>=-11'sd4&&ldx<=11'sd4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(balls>=2'd3)?12'h0E0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd86; if(ldx>=-11'sd4&&ldx<=11'sd4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(strikes>=2'd1)?12'hFE0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd98; if(ldx>=-11'sd4&&ldx<=11'sd4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(strikes>=2'd2)?12'hFE0:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd132; if(ldx>=-11'sd4&&ldx<=11'sd4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(outs>=2'd1)?12'hF11:12'hFFF;
                    ldx=$signed({1'b0,sx})-11'sd144; if(ldx>=-11'sd4&&ldx<=11'sd4&&(int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb=(outs>=2'd2)?12'hF11:12'hFFF;
                end
            end
        end
    end

    always_comb background_color = BAT_UI_PALETTE[background_index * 12 +: 12];

    always_ff @(posedge pclk) begin
        if (reset) begin ball_progress <= 8'd0; flight_start_x <= ZONE_CENTER_X; flight_start_y <= ZONE_CENTER_Y; flight_direction <= 3'd2; flight_type <= 2'd1; end
        else begin
            if (hit_pulse) begin flight_start_x <= ball_center_x; flight_start_y <= BALL_HIT_START_Y; flight_direction <= hit_direction; flight_type <= hit_type; end
            if (scene2 && frame_end && (ball_progress != 8'hFF)) ball_progress <= (ball_progress >= 8'd254) ? 8'hFF : (ball_progress + 8'd2);
            else if (!scene2) ball_progress <= 8'd0;
        end
    end

    batter_collision #(.BAT_WIDTH(IMAGE_W), .BAT_HEIGHT(IMAGE_H), .HITTABLE_PERCENT(HITTABLE_PERCENT)) collision_detector (
        .pclk(pclk), .reset(reset), .swing_pulse(swing_pulse), .scene2(scene2), .frame_end(frame_end),
        .ball_x(ball_center_x), .ball_y(ball_center_y), .ball_radius(ball_radius),
        .pitch_time_ms(pitch_time_ms), .bat_x(object_x), .bat_y(object_y),
        .hit_pulse(hit_pulse), .miss_pulse(miss_pulse), .hit_direction(hit_direction), .hit_type(hit_type)
    );

    always_ff @(posedge pclk) begin
        if (reset) begin
            background_valid_q <= 1'b0; hit_image_q <= 1'b0; zone_border_q <= 1'b0; in_ball_q <= 1'b0; in_object_q <= 1'b0; bat_hollow_q <= 1'b0;
            in_wall_zone_q <= 1'b0; wall_zone_rgb_q <= 12'h000; in_result_text_q <= 1'b0; result_text_rgb_q <= 12'h000;
            in_btnL_prompt_q <= 1'b0;
            in_gameover_text_q <= 1'b0; gameover_rgb_q <= 12'h000; in_title_text_q <= 1'b0; in_title_screen_q <= 1'b1; in_sb_q <= 1'b0; sb_rgb_q <= 12'h000;
        end else begin
            background_valid_q <= valid && in_canvas; hit_image_q <= in_hit_image; zone_border_q <= valid && zone_border && !scene2;
            in_ball_q <= in_ball; in_object_q <= valid && in_object && !scene2; bat_hollow_q <= bat_hollow;
            in_wall_zone_q <= in_wall_zone; wall_zone_rgb_q <= wall_zone_rgb;
            in_result_text_q <= in_result_text; result_text_rgb_q <= result_text_rgb;
            in_btnL_prompt_q <= in_btnL_prompt;
            in_gameover_text_q <= in_gameover_text; gameover_rgb_q <= gameover_rgb;
            in_title_text_q <= in_title_text; in_title_screen_q <= in_title_screen; in_sb_q <= in_sb; sb_rgb_q <= sb_rgb;
        end
    end

    always_comb begin
        vga_r = 4'h0; vga_g = 4'h0; vga_b = 4'h0;
        if (game_over) begin
            if (in_gameover_text_q) begin vga_r = gameover_rgb_q[11:8]; vga_g = gameover_rgb_q[7:4]; vga_b = gameover_rgb_q[3:0]; end
        end else if (in_title_screen_q) begin
            if (in_title_text_q) begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF; end
        end else begin
            if (background_valid_q) begin vga_r = background_color[11:8]; vga_g = background_color[7:4]; vga_b = background_color[3:0]; end
            if (zone_border_q) begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF; end
            if (hit_image_q) begin vga_r = hit_image_pixel[11:8]; vga_g = hit_image_pixel[7:4]; vga_b = hit_image_pixel[3:0]; end
            if (in_wall_zone_q) begin vga_r = wall_zone_rgb_q[11:8]; vga_g = wall_zone_rgb_q[7:4]; vga_b = wall_zone_rgb_q[3:0]; end
            if (in_ball_q) begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'hF; end
            if (in_object_q && bat_pixel != 12'hFFF && bat_pixel != 12'hFFE) begin
                if (bat_hollow_q) begin vga_r = ({1'b0,bat_pixel[11:8]}+{1'b0,vga_r})>>1; vga_g = ({1'b0,bat_pixel[7:4]}+{1'b0,vga_g})>>1; vga_b = ({1'b0,bat_pixel[3:0]}+{1'b0,vga_b})>>1; end
                else begin vga_r = bat_pixel[11:8]; vga_g = bat_pixel[7:4]; vga_b = bat_pixel[3:0]; end
            end
            if (in_result_text_q) begin vga_r = result_text_rgb_q[11:8]; vga_g = result_text_rgb_q[7:4]; vga_b = result_text_rgb_q[3:0]; end
            if (in_btnL_prompt_q) begin vga_r = 4'hF; vga_g = 4'hF; vga_b = 4'h0; end
            if (in_sb_q) begin vga_r = sb_rgb_q[11:8]; vga_g = sb_rgb_q[7:4]; vga_b = sb_rgb_q[3:0]; end
        end
    end
endmodule