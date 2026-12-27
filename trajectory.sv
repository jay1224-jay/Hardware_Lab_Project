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
    assign target_x = 11'sd256 + ({6'd0, aim_x} << 2);
    assign target_y = 11'sd176 + ({6'd0, aim_y} << 2);
    assign dx       = target_x - PITCH_START_X;
    assign dy       = target_y - PITCH_START_Y;

    // 4 種球種位移量
    logic signed [10:0] break_x, break_y;
    always_comb begin
        break_x = 11'sd0;
        break_y = 11'sd0;
        case (pitch_type)
            PITCH_4SEAM:  ;
            PITCH_CURVE:  break_y = (pitch_t * pitch_t) >> 5;
            PITCH_SPLIT:  if (pitch_t > 6'd32) break_y = (pitch_t - 6'd32) << 2;
            PITCH_SINKER: begin
                break_x = is_pitcher ? -((pitch_t * pitch_t) >> 6) : ((pitch_t * pitch_t) >> 6);
                break_y = (pitch_t * pitch_t) >> 6;
            end
        endcase
    end

    // 擊球目標 X 座標 (zone 0~7 對應全壘打牆 8 區中心) & 拋物線高度
    logic signed [10:0] wall_target_x, arc_height;
    assign wall_target_x = 11'sd40 + (zone * 11'sd80);
    assign arc_height    = (fly_t * (7'd60 - fly_t)) >> 3;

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
                if (pitch_t >= PITCH_FRAMES) begin
                    pitch_done <= 1'b1;
                end else begin
                    pitch_t <= pitch_t + 6'd1;
                end
                p_x <= PITCH_START_X + ((dx * $signed({1'b0, pitch_t}) * 11'sd43) >>> 11) + break_x;
                p_y <= PITCH_START_Y + ((dy * $signed({1'b0, pitch_t}) * 11'sd43) >>> 11) + break_y;
                p_r <= is_pitcher ? (6'd16 - (pitch_t >> 2)) : (6'd4 + (pitch_t >> 2));
            end

            // --- 擊球飛出更新 ---
            if (hit_start) begin
                fly_t    <= 7'd0;
                fly_done <= 1'b0;
                h_x      <= HIT_START_X;
                h_y      <= HIT_START_Y;
                h_r      <= 6'd10;
            end else if (tick_60hz && hit_active && !fly_done) begin
                if (fly_t >= FLY_FRAMES) begin
                    fly_done <= 1'b1;
                end else begin
                    fly_t <= fly_t + 7'd1;
                end
                h_x <= HIT_START_X + (((wall_target_x - HIT_START_X) * $signed({1'b0, fly_t}) * 11'sd34) >>> 11);
                h_y <= (HIT_START_Y - (((HIT_START_Y - WALL_Y) * $signed({1'b0, fly_t}) * 11'sd34) >>> 11)) - arc_height;
                h_r <= 6'd10 - (fly_t >> 3);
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