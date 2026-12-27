module trajectory (
    input  logic        clk,            
    input  logic        rst,
    input  logic        tick_60hz,      
    input  logic        is_pitcher,     // 1: 投手視角(大→小), 0: 打者視角(小→大)

    // --- 動作控制 ---
    input  logic        pitch_active,   // 1: 正在投球飛行
    input  logic        pitch_start,    // 1-cycle 脈衝：啟動投球動畫
    input  logic        hit_active,     // 1: 正在擊球飛出 (result >= RESULT_OUT)
    input  logic        hit_start,      // 1-cycle 脈衝：啟動擊球飛出動畫

    // --- 投球參數 ---
    input  logic [1:0]  pitch_type,     // 0:4SEAM, 1:CURVE, 2:SPLIT, 3:SINKER
    input  logic [4:0]  aim_x,          // 0~31
    input  logic [4:0]  aim_y,          // 0~31

    // --- 擊球參數 ---
    input  logic [2:0]  zone,           // 0~7 全壘打牆分區

    // --- 統一輸出給 vga_render.sv / batter.sv ---
    output logic signed [10:0] ball_x,  // 目前球心 X (投球或擊球二選一)
    output logic signed [10:0] ball_y,  // 目前球心 Y
    output logic        [5:0]  ball_r,  // 目前球半徑

    output logic        [5:0]  pitch_t, // 0~48 幀 (給 batter.sv 判揮棒時機)
    output logic               pitch_done,
    output logic               fly_done
);

    // =========================================================
    // 1. 參數定義
    // =========================================================
    parameter PITCH_FRAMES = 48;       // 投球飛行 0.8 秒
    parameter FLY_FRAMES   = 60;       // 飛球飛行 1.0 秒

    parameter signed [10:0] PITCH_START_X = 11'sd320;
    parameter signed [10:0] PITCH_START_Y = 11'sd180;
    parameter signed [10:0] HIT_START_X   = 11'sd320;
    parameter signed [10:0] HIT_START_Y   = 11'sd390;
    parameter signed [10:0] WALL_Y        = 11'sd150;
    
    parameter PITCH_4SEAM  = 2'd0;
    parameter PITCH_CURVE  = 2'd1;
    parameter PITCH_SPLIT  = 2'd2;
    parameter PITCH_SINKER = 2'd3;

    // =========================================================
    // 2. 內部暫存器 (分開存投球與擊球座標)
    // =========================================================
    logic signed [10:0] p_x, p_y;
    logic        [5:0]  p_r;

    logic signed [10:0] h_x, h_y;
    logic        [5:0]  h_r;
    logic        [6:0]  fly_t;

    // =========================================================
    // 3. 組合邏輯：計算變化球偏移 & 飛球拋物線高度
    // =========================================================
    // 投球目標座標映射 (0~31 -> 256~380 / 176~300)
    logic signed [10:0] target_x, target_y, dx, dy;
    logic signed [23:0] dx_wide, dy_wide, pitch_t_wide;
    logic [11:0] pitch_t_sq;
    logic [7:0] pitch_t_ext;
    assign target_x = 11'sd256 + ({6'd0, aim_x} << 2);
    assign target_y = 11'sd176 + ({6'd0, aim_y} << 2);
    assign dx       = target_x - PITCH_START_X;
    assign dy       = target_y - PITCH_START_Y;
    assign pitch_t_ext = {2'd0, pitch_t};
    assign pitch_t_sq = {6'd0, pitch_t} * {6'd0, pitch_t};
    assign dx_wide = dx;
    assign dy_wide = dy;
    assign pitch_t_wide = {18'd0, pitch_t};

    // 4 種球種位移量
    logic signed [10:0] break_x, break_y;
    always_comb begin
        break_x = 11'sd0;
        break_y = 11'sd0;
        case (pitch_type)
            PITCH_4SEAM:  ;
            PITCH_CURVE:  break_y = $signed({1'b0, (pitch_t_sq >> 5)});
            PITCH_SPLIT:  if (pitch_t > 6'd32)
                              break_y = $signed({3'd0, (pitch_t_ext - 8'd32), 2'b00});
            PITCH_SINKER: begin
                break_x = is_pitcher ? -$signed({1'b0, (pitch_t_sq >> 6)}) :
                                       $signed({1'b0, (pitch_t_sq >> 6)});
                break_y = $signed({1'b0, (pitch_t_sq >> 6)});
            end
        endcase
    end

    // 擊球目標 X 座標 (zone 0~7 對應全壘打牆 8 區中心) & 拋物線高度
    logic signed [10:0] wall_target_x, arc_height;
    logic signed [23:0] wall_dx_wide, wall_dy_wide, fly_t_wide;
    logic [13:0] fly_curve_product;
    logic signed [23:0] pitch_x_scaled, pitch_y_scaled;
    logic signed [23:0] hit_x_scaled, hit_y_scaled;
    assign wall_target_x = 11'sd40 + (zone * 11'sd80);
    assign fly_curve_product = {7'd0, fly_t} * (14'd60 - {7'd0, fly_t});
    assign arc_height = $signed({1'b0, (fly_curve_product >> 3)});
    assign wall_dx_wide = wall_target_x - HIT_START_X;
    assign wall_dy_wide = HIT_START_Y - WALL_Y;
    assign fly_t_wide = {17'd0, fly_t};
    assign pitch_x_scaled = dx_wide * pitch_t_wide * 24'sd43;
    assign pitch_y_scaled = dy_wide * pitch_t_wide * 24'sd43;
    assign hit_x_scaled = wall_dx_wide * fly_t_wide * 24'sd34;
    assign hit_y_scaled = wall_dy_wide * fly_t_wide * 24'sd34;

    // =========================================================
    // 4. 時序邏輯：60Hz 更新投球與擊球位置
    // =========================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            pitch_t    <= 6'd0;
            pitch_done <= 1'b0;
            p_x        <= PITCH_START_X;
            p_y        <= PITCH_START_Y;
            p_r        <= is_pitcher ? 6'd16 : 6'd4;

            fly_t      <= 7'd0;
            fly_done   <= 1'b0;
            h_x        <= HIT_START_X;
            h_y        <= HIT_START_Y;
            h_r        <= 6'd10;
        end else begin
            // --- 投球更新 ---
            if (pitch_start) begin
                pitch_t    <= 6'd0;
                pitch_done <= 1'b0;
                p_x        <= PITCH_START_X;
                p_y        <= PITCH_START_Y;
                p_r        <= is_pitcher ? 6'd16 : 6'd4;
            end else if (tick_60hz && pitch_active && !pitch_done) begin
                if (pitch_t >= PITCH_FRAMES - 1) begin
                    pitch_done <= 1'b1;
                    p_x <= target_x + break_x;
                    p_y <= target_y + break_y;
                    p_r <= is_pitcher ? 6'd4 : 6'd16;
                end else begin
                    pitch_t <= pitch_t + 6'd1;
                    p_x <= PITCH_START_X + (pitch_x_scaled >>> 11) + break_x;
                    p_y <= PITCH_START_Y + (pitch_y_scaled >>> 11) + break_y;
                    p_r <= is_pitcher ? (6'd16 - (pitch_t >> 2)) :
                                         (6'd4 + (pitch_t >> 2));
                end
            end

            // --- 擊球飛出更新 ---
            if (hit_start) begin
                fly_t    <= 7'd0;
                fly_done <= 1'b0;
                h_x      <= HIT_START_X;
                h_y      <= HIT_START_Y;
                h_r      <= 6'd10;
            end else if (tick_60hz && hit_active && !fly_done) begin
                if (fly_t >= FLY_FRAMES - 1) begin
                    fly_done <= 1'b1;
                    h_x <= wall_target_x;
                    h_y <= WALL_Y;
                    h_r <= 6'd3;
                end else begin
                    fly_t <= fly_t + 7'd1;
                    h_x <= HIT_START_X + (hit_x_scaled >>> 11);
                    h_y <= (HIT_START_Y - (hit_y_scaled >>> 11)) - arc_height;
                    h_r <= 6'd10 - (fly_t >> 3);
                end
            end
        end
    end

    // =========================================================
    // 5. 輸出選擇 (擊球優先，否則輸出投球)
    // =========================================================
    always_comb begin
        if (hit_active) begin
            ball_x = h_x;
            ball_y = h_y;
            ball_r = h_r;
        end else begin
            ball_x = p_x;
            ball_y = p_y;
            ball_r = p_r;
        end
    end
endmodule