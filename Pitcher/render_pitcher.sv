module renderer_pitcher (
    input logic clk_25m, 
    input logic rst, 
    input logic tick_60hz, 
    input logic valid,
    input logic [9:0] h_cnt, 
    input logic [9:0] v_cnt, 
    input logic [1:0] pitch_type,
    input logic [4:0] aim_x, 
    input logic [4:0] aim_y,
    input logic signed [10:0] ball_x, 
    input logic signed [10:0] ball_y, 
    input logic [5:0] ball_r,
    input logic pitch_active, 
    input logic [2:0] pitch_state,
    input logic signed [10:0] trail_x [0:15], 
    input logic signed [10:0] trail_y [0:15], 
    input logic [15:0] trail_valid,
    input logic [3:0] away_score, 
    input logic [3:0] home_score,
    input logic [1:0] balls, 
    input logic [1:0] strikes, 
    input logic [1:0] outs, 
    input logic [2:0] bases,
    input logic hit_anim_active, 
    input logic hit_result_show, input logic hit_result_is_hit,
    input logic signed [10:0] hit_ball_x, 
    input logic signed [10:0] hit_ball_y, 
    input logic [5:0] hit_ball_r,
    input logic in_title_screen, 
    input logic game_over, 
    input logic [1:0] game_result,
    output logic [3:0] vgaRed, 
    output logic [3:0] vgaGreen, 
    output logic [3:0] vgaBlue
);
    localparam signed [10:0] ZONE_CX = 11'sd367, ZONE_CY = 11'sd250;
    localparam logic [9:0] CROSS_CX = 10'd320, CROSS_CY = 10'd62;

    logic [4:0] blink_cnt; logic blink_on;
    always_ff @(posedge clk_25m) begin
        if (rst) blink_cnt <= 5'd0; 
        else if (tick_60hz) blink_cnt <= blink_cnt + 5'd1;
    end
    assign blink_on = blink_cnt[3];

    logic [18:0] background_addr; 
    logic [3:0]  background_index; 
    logic [11:0] bg_rgb;
    assign background_addr = (v_cnt * 17'd640) + h_cnt;
    blk_mem_pitch_ui pitcher_background (.clka(clk_25m), .wea(1'b0), .addra(background_addr), .dina(4'd0), .douta(background_index));

    always_comb case (background_index)
        4'd0:  bg_rgb = 12'hEDD; 4'd1:  bg_rgb = 12'h8A4;
        4'd2:  bg_rgb = 12'h693; 4'd3:  bg_rgb = 12'hB74;
        4'd4:  bg_rgb = 12'h864; 4'd5:  bg_rgb = 12'h753;
        4'd6:  bg_rgb = 12'h253; 4'd7:  bg_rgb = 12'h244;
        4'd8:  bg_rgb = 12'h243; 4'd9:  bg_rgb = 12'h242;
        4'd10: bg_rgb = 12'h143; 4'd11: bg_rgb = 12'h322;
        4'd12: bg_rgb = 12'h123; 4'd13: bg_rgb = 12'h112;
        4'd14: bg_rgb = 12'h101; 4'd15: bg_rgb = 12'h120;
        default: bg_rgb = 12'hEDD;
    endcase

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
            "C":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10000;3:font_row=5'b10000;4:font_row=5'b10000;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "E":case(row)0:font_row=5'b11111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b11110;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "H":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11111;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "I":case(row)0:font_row=5'b01110;1:font_row=5'b00100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "K":case(row)0:font_row=5'b10001;1:font_row=5'b10010;2:font_row=5'b10100;3:font_row=5'b11000;4:font_row=5'b10100;5:font_row=5'b10010;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "L":case(row)0:font_row=5'b10000;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b10000;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b11111;default:font_row=5'b00000;endcase
            "M":case(row)0:font_row=5'b10001;1:font_row=5'b11011;2:font_row=5'b10101;3:font_row=5'b10101;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "N":case(row)0:font_row=5'b10001;1:font_row=5'b11001;2:font_row=5'b10101;3:font_row=5'b10011;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "O":case(row)0:font_row=5'b01110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "P":case(row)0:font_row=5'b11110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11110;4:font_row=5'b10000;5:font_row=5'b10000;6:font_row=5'b10000;default:font_row=5'b00000;endcase
            "R":case(row)0:font_row=5'b11110;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b11110;4:font_row=5'b10100;5:font_row=5'b10010;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "S":case(row)0:font_row=5'b01111;1:font_row=5'b10000;2:font_row=5'b10000;3:font_row=5'b01110;4:font_row=5'b00001;5:font_row=5'b00001;6:font_row=5'b11110;default:font_row=5'b00000;endcase
            "T":case(row)0:font_row=5'b11111;1:font_row=5'b00100;2:font_row=5'b00100;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "U":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b10001;6:font_row=5'b01110;default:font_row=5'b00000;endcase
            "V":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10001;4:font_row=5'b10001;5:font_row=5'b01010;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            "W":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b10001;3:font_row=5'b10101;4:font_row=5'b10101;5:font_row=5'b11011;6:font_row=5'b10001;default:font_row=5'b00000;endcase
            "Y":case(row)0:font_row=5'b10001;1:font_row=5'b10001;2:font_row=5'b01010;3:font_row=5'b00100;4:font_row=5'b00100;5:font_row=5'b00100;6:font_row=5'b00100;default:font_row=5'b00000;endcase
            default:font_row=5'b00000;
        endcase
    endfunction

    logic signed [10:0] px_s, py_s, aim_px, aim_py;
    assign px_s = $signed({1'b0, h_cnt}); 
    assign py_s = $signed({1'b0, v_cnt});
    assign aim_px = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
    assign aim_py = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);

    logic signed [11:0] dx, dy, hdx, hdy, adx, ady;
    logic [11:0] abs_dx, abs_dy, abs_hdx, abs_hdy, abs_adx, abs_ady;
    logic in_ball, in_hit_ball, in_aim_circle, in_zone;

    assign dx = px_s - ball_x; 
    assign dy = py_s - ball_y;
    assign abs_dx = dx[11] ? -dx : dx; 
    assign abs_dy = dy[11] ? -dy : dy;
    assign in_ball = pitch_active && (abs_dx <= {6'd0, ball_r}) && (abs_dy <= {6'd0, ball_r}) &&
                     (({12'd0, abs_dx} * {12'd0, abs_dx}) + ({12'd0, abs_dy} * {12'd0, abs_dy}) <= ({18'd0, ball_r} * {18'd0, ball_r}));

    assign hdx = px_s - hit_ball_x; 
    assign hdy = py_s - hit_ball_y;
    assign abs_hdx = hdx[11] ? -hdx : hdx; 
    assign abs_hdy = hdy[11] ? -hdy : hdy;
    assign in_hit_ball = hit_anim_active && (abs_hdx <= {6'd0, hit_ball_r}) && (abs_hdy <= {6'd0, hit_ball_r}) &&
                         (({12'd0, abs_hdx} * {12'd0, abs_hdx}) + ({12'd0, abs_hdy} * {12'd0, abs_hdy}) <= ({18'd0, hit_ball_r} * {18'd0, hit_ball_r}));

    assign adx = px_s - aim_px; 
    assign ady = py_s - aim_py;
    assign abs_adx = adx[11] ? -adx : adx; 
    assign abs_ady = ady[11] ? -ady : ady;
    assign in_aim_circle = (pitch_state == 3'd1) && (abs_adx <= 12'd4) && (abs_ady <= 12'd4) &&
                           ((({12'd0, abs_adx} * {12'd0, abs_adx}) + ({12'd0, abs_ady} * {12'd0, abs_ady})) >= 24'd9) &&
                           ((({12'd0, abs_adx} * {12'd0, abs_adx}) + ({12'd0, abs_ady} * {12'd0, abs_ady})) <= 24'd16);

    assign in_zone = ((((h_cnt >= 10'd338 && h_cnt <= 10'd339) || (h_cnt >= 10'd395 && h_cnt <= 10'd396)) && (v_cnt >= 10'd220 && v_cnt <= 10'd280)) ||
                      (((v_cnt >= 10'd220 && v_cnt <= 10'd221) || (v_cnt >= 10'd279 && v_cnt <= 10'd280)) && (h_cnt >= 10'd338 && h_cnt <= 10'd396)));

    logic in_trail_dot;
    always_comb begin
        logic signed [11:0] tdx, tdy; integer k; in_trail_dot = 1'b0;
        if (pitch_active) for (k = 0; k < 16; k = k + 1) if (trail_valid[k]) begin
            tdx = px_s - trail_x[k]; tdy = py_s - trail_y[k];
            if ((tdx >= -12'sd1 && tdx <= 12'sd1) && (tdy >= -12'sd1 && tdy <= 12'sd1)) in_trail_dot = 1'b1;
        end
    end

    logic in_title_txt;
    always_comb begin
        logic [9:0] tx, ty; logic [4:0] idx; logic [2:0] col, row; logic [7:0] ch; logic [4:0] bits;
        in_title_txt = 1'b0; ch = " ";
        if (in_title_screen && h_cnt >= 10'd104 && h_cnt < 10'd536 && v_cnt >= 10'd226 && v_cnt < 10'd254) begin
            tx = h_cnt - 10'd104; ty = v_cnt - 10'd226; idx = tx / 10'd24; col = (tx % 10'd24) >> 2; row = ty >> 2;
            if (col < 3'd5) begin
                case (idx)
                    0:ch="S";1:ch="H";2:ch="O";3:ch="H";4:ch="E";5:ch="I";6:ch=" ";
                    7:ch="V";8:ch=".";9:ch="S";10:ch=".";11:ch=" ";
                    12:ch="O";13:ch="H";14:ch="T";15:ch="A";16:ch="N";17:ch="I";default:ch=" ";
                endcase
                bits = font_row(ch, row); if (bits[4 - col]) in_title_txt = 1'b1;
            end
        end
    end

    logic in_ui_cross, in_ui_txt, show_ui, show_up, show_down, show_left, show_right;
    assign show_ui = ((pitch_state == 3'd0) || (pitch_state == 3'd4)) && !game_over && !in_title_screen;
    assign show_up = show_ui && !((pitch_state == 3'd4) && (pitch_type == 2'd0) && !blink_on);
    assign show_left = show_ui && !((pitch_state == 3'd4) && (pitch_type == 2'd1) && !blink_on);
    assign show_down = show_ui && !((pitch_state == 3'd4) && (pitch_type == 2'd2) && !blink_on);
    assign show_right = show_ui && !((pitch_state == 3'd4) && (pitch_type == 2'd3) && !blink_on);

    always_comb begin
        logic signed [10:0] cdx, cdy; 
        logic [9:0] tx, ty; 
        logic [2:0] char_idx, col_idx, row_idx; 
        logic [7:0] ch; 
        logic [4:0] bits;
        logic arr_up, arr_down, arr_left, arr_right, arr_center, txt_up, txt_down, txt_left, txt_right;
        cdx = px_s - $signed({1'b0, CROSS_CX}); 
        cdy = py_s - $signed({1'b0, CROSS_CY});
        arr_center = (cdx == 0) && (cdy == 0);
        arr_up = ((cdx == 0) && (cdy >= -11'sd16 && cdy < 0)) || ((cdy >= -11'sd22 && cdy <= -11'sd16) && (cdx >= -(cdy + 11'sd22)) && (cdx <= (cdy + 11'sd22)));
        arr_down = ((cdx == 0) && (cdy > 0 && cdy <= 11'sd16)) || ((cdy >= 11'sd16 && cdy <= 11'sd22) && (cdx >= -(11'sd22 - cdy)) && (cdx <= (11'sd22 - cdy)));
        arr_left = ((cdy == 0) && (cdx >= -11'sd16 && cdx < 0)) || ((cdx >= -11'sd22 && cdx <= -11'sd16) && (cdy >= -(cdx + 11'sd22)) && (cdy <= (cdx + 11'sd22)));
        arr_right = ((cdy == 0) && (cdx > 0 && cdx <= 11'sd16)) || ((cdx >= 11'sd16 && cdx <= 11'sd22) && (cdy >= -(11'sd22 - cdx)) && (cdy <= (11'sd22 - cdx)));
        in_ui_cross = (show_ui && arr_center) || (show_up && arr_up) || (show_down && arr_down) || (show_left && arr_left) || (show_right && arr_right);
        txt_up = 0; 
        txt_down = 0; 
        txt_left = 0; 
        txt_right = 0; 
        ch = 8'h20;
        if (h_cnt>=10'd305 && h_cnt<10'd335 && v_cnt>=10'd30 && v_cnt<10'd37) begin 
            tx = h_cnt-10'd305; 
            ty = v_cnt-10'd30; 
            char_idx = tx/6; 
            col_idx = tx%6; 
            row_idx = ty[2:0]; 
            if(col_idx<5) begin 
                case(char_idx)
                    0: ch = "4";
                    1: ch = "S";
                    2: ch = "E";
                    3: ch = "A";
                    4: ch = "M";
                    default: ch = " ";
                endcase 
                bits = font_row(ch,row_idx); 
                txt_up = bits[4-col_idx]; 
            end 
        end 
    else if (h_cnt>=10'd305 && h_cnt<10'd335 && v_cnt>=10'd88 && v_cnt<10'd95) begin 
        tx = h_cnt-10'd305; 
        ty = v_cnt-10'd88; 
        char_idx = tx/6; 
        col_idx = tx%6; 
        row_idx = ty[2:0]; 
        if(col_idx<5) begin 
            case(char_idx)
                0: ch = "S";
                1: ch = "P";
                2: ch = "L";
                3: ch = "I";
                4: ch = "T";
                default: ch = " ";
            endcase 
            bits = font_row(ch,row_idx); 
            txt_down = bits[4-col_idx]; 
        end 
    end
    else if (h_cnt>=10'd263&&h_cnt<10'd293&&v_cnt>=10'd59&&v_cnt<10'd66) begin 
        tx=h_cnt-10'd263; 
        ty=v_cnt-10'd59; 
        char_idx=tx/6; 
        col_idx=tx%6; 
        row_idx=ty[2:0]; 
        if(col_idx<5) begin 
            case(char_idx)
                0: ch = "C";
                1: ch = "U";
                2: ch = "R";
                3: ch = "V";
                4: ch = "E";
                default: ch = " ";
            endcase 
            bits = font_row(ch,row_idx); 
            txt_left = bits[4-col_idx]; 
        end 
    end
    else if (h_cnt>=10'd348 && h_cnt<10'd384 && v_cnt>=10'd59 && v_cnt<10'd66) begin 
        tx = h_cnt-10'd348; 
        ty = v_cnt-10'd59; 
        char_idx = tx/6; 
        col_idx = tx%6; 
        row_idx = ty[2:0]; 
        if(col_idx<5) begin 
            case(char_idx)
                0: ch = "S";
                1: ch = "I";
                2: ch = "N";
                3: ch = "K";
                4: ch = "E";
                5: ch = "R";
                default: ch = " ";
            endcase 
            bits = font_row(ch,row_idx); 
            txt_right = bits[4-col_idx]; 
        end 
    end
    in_ui_txt = (show_up && txt_up) || (show_down && txt_down) || (show_left && txt_left) || (show_right && txt_right);
end

    logic in_result_txt; logic [11:0] result_txt_rgb;
    always_comb begin
        logic [2:0] r_idx, r_col, r_row; 
        logic [7:0] rch; 
        logic [4:0] rbits;
        in_result_txt = 1'b0; 
        result_txt_rgb = 12'h000;
        if (hit_result_show && !game_over && h_cnt>=10'd284 && h_cnt<10'd356 && v_cnt>=10'd105 && v_cnt<10'd133) begin
            r_idx = (h_cnt-10'd284)/10'd24; 
            r_col = ((h_cnt-10'd284)%10'd24)>>2; 
            r_row = (v_cnt-10'd105)>>2;
            if (r_col<5) begin
                if (hit_result_is_hit) begin 
                    case(r_idx) 
                        0: rch = "H";
                        1: rch = "I";
                        2: rch = "T";
                        default: rch = " ";
                    endcase 
                    result_txt_rgb = 12'h0F0; 
                end else begin 
                    case(r_idx)
                        0: rch = "O";
                        1: rch = "U";
                        2: rch = "T";
                        default: rch = " ";
                    endcase 
                    result_txt_rgb = 12'hF22; 
                end
                rbits = font_row(rch,r_row); 
                if(rbits[4-r_col]) in_result_txt = 1'b1;
            end
        end
    end

    logic in_gameover_txt; 
    logic [11:0] gameover_rgb;
    always_comb begin
        logic [9:0] gx, gy; 
        logic [2:0] g_idx, g_col, g_row; 
        logic [7:0] gch; 
        logic [4:0] gbits;
        in_gameover_txt = 1'b0; 
        gameover_rgb = 12'h000; 
        gch = " ";
        if (game_over) begin
            if (game_result==2'd2 && h_cnt>=10'd224 && h_cnt<10'd416 && v_cnt>=10'd212 && v_cnt<10'd268) begin
                gx = h_cnt-10'd224; 
                gy = v_cnt-10'd212; 
                g_idx = gx/10'd48; 
                g_col = (gx%10'd48)>>3; 
                g_row = gy>>3;
                if (g_col<5) begin 
                    case(g_idx)
                        0: gch = "L";
                        1: gch = "O";
                        2: gch = "S";
                        3: gch = "E";
                        default: gch = " ";
                    endcase
                    gbits = font_row(gch, g_row);
                    if (gbits[4 - g_col]) begin
                        in_gameover_txt = 1'b1;
                        gameover_rgb = 12'hF22;
                    end
                end
            end else if ((game_result == 2'd1 || game_result == 2'd3) && h_cnt >= 10'd248 && h_cnt < 10'd392 && v_cnt >= 10'd212 && v_cnt < 10'd268) begin
                gx = h_cnt - 10'd248;
                gy = v_cnt - 10'd212;
                g_idx = gx / 10'd48;
                g_col = (gx % 10'd48) >> 3;
                g_row = gy >> 3;
                if (g_col < 5) begin
                    if (game_result == 2'd1) begin
                        case (g_idx)
                            0: gch = "W";
                            1: gch = "I";
                            2: gch = "N";
                            default: gch = " ";
                        endcase
                        gameover_rgb = 12'h0F0;
                    end
                    else begin
                        case (g_idx)
                            0: gch = "T";
                            1: gch = "I";
                            2: gch = "E";
                            default: gch = " ";
                        endcase
                        gameover_rgb = 12'hFF0;
                    end
                    gbits=font_row(gch,g_row); if(gbits[4-g_col]) in_gameover_txt=1'b1;
                end
            end
        end
    end

    logic in_sb; logic [11:0] sb_rgb;
    always_comb begin
        logic [9:0] sx, sy, tx, ty; 
        logic [2:0] char_idx, col_idx, row_idx; 
        logic [7:0] ch; 
        logic [4:0] bits; 
        logic signed [10:0] bdx, bdy, ldx, ldy;
        in_sb  = 0; 
        sb_rgb = 0; 
        ch     = 8'h20;
        if (h_cnt >= 10'd460 && h_cnt < 10'd628 && v_cnt >= 10'd400 && v_cnt < 10'd470) begin
            in_sb  = 1; 
            sx     = h_cnt-10'd460; 
            sy     = v_cnt-10'd400; 
            sb_rgb = 12'h123;
            if (sx==0 || sx==167 || sy==0 || sy==69) sb_rgb=12'h89A;
            else if (sy==23||sy==46) sb_rgb=12'h567;
            else if (sy<23&&sx<116) begin
                if (sx<6) sb_rgb=12'h02B;
                else if (sx>=84) begin 
                    sb_rgb=12'hFFF; 
                    if(sx>=95 && sx<105 && sy>=5 && sy<19) begin 
                        col_idx = (sx-95)>>1; 
                        row_idx = (sy-5)>>1; 
                        ch      = 8'h30+{4'd0,away_score}; 
                        bits    = font_row(ch,row_idx); 
                        if(bits[4-col_idx]) sb_rgb=12'h000; 
                    end 
                end else begin 
                    sb_rgb = 12'h234; 
                    if(sx>=14 && sx<62 && sy>=5 && sy<19) begin 
                        tx       = sx-14; 
                        ty       = sy-5; 
                        char_idx = tx/12; 
                        col_idx  = (tx%12)>>1; 
                        row_idx  = ty>>1; 
                        if(col_idx<5) begin 
                            case(char_idx) 
                                0: ch = "A";
                                1: ch = "W";
                                2: ch = "A";
                                3: ch = "Y";
                                default: ch = " ";
                            endcase 
                            bits = font_row(ch,row_idx); 
                            if(bits[4-col_idx]) sb_rgb=12'hFFF; 
                        end 
                    end 
                end
            end else if (sy>23 && sy<46 && sx<116) begin
                if (sx<6) sb_rgb=12'h06A;
                else if (sx>=84) begin 
                    sb_rgb=12'hFFF; 
                    if(sx>=95 && sx<105 && sy>=28 && sy<42) begin 
                        col_idx = (sx-95)>>1; 
                        row_idx = (sy-28)>>1; 
                        ch      = 8'h30+{4'd0,home_score}; 
                        bits    = font_row(ch,row_idx); 
                        if(bits[4-col_idx]) sb_rgb = 12'h000; 
                    end 
                end else begin 
                    sb_rgb = 12'h234; 
                    if(sx>=14 && sx<62 && sy>=28 && sy<42) begin
                        tx       = sx-14; 
                        ty       = sy-28; 
                        char_idx = tx/12; 
                        col_idx  = (tx%12)>>1; 
                        row_idx  = ty>>1; 
                        if(col_idx<5) begin 
                            case(char_idx)
                                0: ch = "H";
                                1: ch = "O";
                                2: ch = "M";
                                3: ch = "E";
                                default: ch = " ";
                            endcase
                            bits = font_row(ch,row_idx);
                            if(bits[4-col_idx]) sb_rgb = 12'hFFF;
                        end
                    end
                end
            end else if (sy<46&&sx>=116) begin
                sb_rgb = 12'h112;
                bdx    = $signed({1'b0,sx})-11'sd142; 
                bdy    = $signed({1'b0,sy})-11'sd14; 
                if((bdx<0 ? -bdx : bdx)+(bdy<0 ? -bdy : bdy)<=8) sb_rgb = bases[1] ? 12'hF11 : 12'hFFF;
                bdx = $signed({1'b0,sx})-11'sd131; 
                bdy = $signed({1'b0,sy})-11'sd25; 
                if((bdx<0 ? -bdx : bdx)+(bdy<0 ? -bdy : bdy)<=8) sb_rgb = bases[2] ? 12'hF11 : 12'hFFF;
                bdx = $signed({1'b0,sx})-11'sd153; 
                bdy = $signed({1'b0,sy})-11'sd25; 
                if((bdx<0 ? -bdx : bdx)+(bdy<0 ? -bdy : bdy)<=8) sb_rgb = bases[0] ? 12'hF11 : 12'hFFF;
            end else if (sy>46) begin
                sb_rgb = 12'h112;
                if(sx>=12 && sx<17 && sy>=54 && sy<61) begin 
                    bits = font_row("B",sy-54); 
                    if(bits[4-(sx-12)]) sb_rgb = 12'hFFF; 
                end else if(sx>=70 && sx<75 && sy>=54 && sy<61) begin 
                    bits = font_row("S",sy-54); 
                    if(bits[4-(sx-70)]) sb_rgb = 12'hFFF; 
                end else if(sx>=116 && sx<121 && sy>=54 && sy<61) begin 
                    bits = font_row("O",sy-54); 
                    if(bits[4-(sx-116)]) sb_rgb = 12'hFFF; 
                end
                ldy = $signed({1'b0,sy})-11'sd57;
                if(ldy>=-4 && ldy<=4) begin
                    ldx = $signed({1'b0,sx})-11'sd28; 
                    if(ldx>=-4 && ldx<=4 && (int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb = (balls>=1) ? 12'h0E0 : 12'hFFF;
                    ldx = $signed({1'b0,sx})-11'sd40; 
                    if(ldx>=-4 && ldx<=4 && (int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb = (balls>=2) ? 12'h0E0 : 12'hFFF;
                    ldx = $signed({1'b0,sx})-11'sd52; 
                    if(ldx>=-4 && ldx<=4 && (int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb = (balls>=3) ? 12'h0E0 : 12'hFFF;
                    ldx = $signed({1'b0,sx})-11'sd86; 
                    if(ldx>=-4 && ldx<=4 && (int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb = (strikes>=1) ? 12'hFE0 : 12'hFFF;
                    ldx = $signed({1'b0,sx})-11'sd98; 
                    if(ldx>=-4 && ldx<=4 && (int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb = (strikes>=2) ? 12'hFE0 : 12'hFFF;
                    ldx = $signed({1'b0,sx})-11'sd132; 
                    if(ldx>=-4 && ldx<=4 && (int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb = (outs>=1) ? 12'hF11 : 12'hFFF;
                    ldx = $signed({1'b0,sx})-11'sd144; 
                    if(ldx>=-4 && ldx<=4 && (int'(ldx)*int'(ldx)+int'(ldy)*int'(ldy)<=18)) sb_rgb = (outs>=2) ? 12'hF11 : 12'hFFF;
                end
            end
        end
    end

    logic valid_d, in_ball_d, in_hit_ball_d, in_trail_d, in_aim_d, in_zone_d, in_ui_cross_d, in_ui_txt_d, in_result_txt_d, in_gameover_txt_d, in_title_txt_d, in_title_screen_d, in_sb_d;
    logic [11:0] result_txt_rgb_d, gameover_rgb_d, sb_rgb_d;

    always_ff @(posedge clk_25m) begin
        valid_d           <= valid; 
        in_ball_d         <= in_ball; 
        in_hit_ball_d     <= in_hit_ball; 
        in_trail_d        <= in_trail_dot;
        in_aim_d          <= in_aim_circle; 
        in_zone_d         <= in_zone; 
        in_ui_cross_d     <= in_ui_cross; 
        in_ui_txt_d       <= in_ui_txt;
        in_result_txt_d   <= in_result_txt; 
        result_txt_rgb_d  <= result_txt_rgb;
        in_gameover_txt_d <= in_gameover_txt; 
        gameover_rgb_d    <= gameover_rgb;
        in_title_txt_d    <= in_title_txt; 
        in_title_screen_d <= in_title_screen; 
        in_sb_d           <= in_sb; 
        sb_rgb_d          <= sb_rgb;
    end

    always_comb begin
        if (!valid_d) {vgaRed, vgaGreen, vgaBlue} = 12'h000;
        else if (game_over) {vgaRed, vgaGreen, vgaBlue} = in_gameover_txt_d ? gameover_rgb_d : 12'h000;
        else if (in_title_screen_d) {vgaRed, vgaGreen, vgaBlue} = in_title_txt_d ? 12'hFFF : 12'h000;
        else if (in_sb_d) {vgaRed, vgaGreen, vgaBlue} = sb_rgb_d;
        else if (in_result_txt_d) {vgaRed, vgaGreen, vgaBlue} = result_txt_rgb_d;
        else if (in_hit_ball_d || in_ball_d) {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        else if (in_trail_d) {vgaRed, vgaGreen, vgaBlue} = 12'hF00;
        else if (in_ui_txt_d || in_ui_cross_d) {vgaRed, vgaGreen, vgaBlue} = 12'hFF0;
        else if (in_aim_d) {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        else if (in_zone_d) {vgaRed, vgaGreen, vgaBlue} = 12'hFFF;
        else {vgaRed, vgaGreen, vgaBlue} = bg_rgb;
    end
endmodule