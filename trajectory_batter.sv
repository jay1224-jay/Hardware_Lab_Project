module trajectory_batter #(
    parameter integer ZONE_CENTER_X       = 320,
    parameter integer ZONE_CENTER_Y       = 275,
    parameter integer PITCH_START_X       = 300,
    parameter integer PITCH_START_Y       = 200,
    parameter integer PITCH_DELAY_FRAMES  = 180, // 出手前等待幀數（約 3 秒）
    parameter integer PITCH_TRAVEL_FRAMES = 60   // 球飛到好球帶的幀數（約 1 秒）
) (
    input  logic               clk,          // 建議接 25MHz (pclk)
    input  logic               rst,
    input  logic               frame_tick,   // 每幀拉高 1 個 clock（60Hz）
    input  logic               pitch_start,  // 開始投球觸發訊號（脈衝）
    input  logic               pitch_reset,  // 提前重置球路（例如揮空重置）

    input  logic [1:0]         pitch_type,   // 0:直球 1:滑球 2:指叉 3:伸卡
    input  logic [4:0]         aim_x,        // 0~31, 中心 16
    input  logic [4:0]         aim_y,        // 0~31, 中心 16

    output logic signed [10:0] ball_x,       // 目前球心 X（可直接接給 render）
    output logic signed [10:0] ball_y,       // 目前球心 Y（可直接接給 render）
    output logic [4:0]         ball_r,       // 目前球體半徑（由 2 放大到 8）
    output logic               pitch_active, // 球正在飛行中（1:顯示飛行球）
    output logic               pitch_done    // 球已進壘（拉高 1 個 clock）
);

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1; // 滑球（打者視角：往右下急墜）
    localparam logic [1:0] PITCH_SPLIT  = 2'd2; // 指叉球（垂直急墜）
    localparam logic [1:0] PITCH_SINKER = 2'd3; // 伸卡球（打者視角：往左下急墜）

    // 內部狀態與參數鎖存
    logic [7:0]  delay_cnt;
    logic [5:0]  pitch_progress;
    logic        waiting_delay;
    logic [1:0]  cur_pitch_type;
    logic [4:0]  cur_aim_x, cur_aim_y;

    // 軌跡運算訊號
    logic signed [10:0] pitch_target_x, pitch_target_y;
    logic signed [23:0] split_drop;
    logic signed [10:0] pitch_break_x, pitch_break_y;
    logic signed [18:0] pitch_dx, pitch_dy;
    logic signed [18:0] pitch_delta_x, pitch_delta_y;
    logic signed [18:0] progress_wide;

    // ------------------------------------------------------------------------
    // 1. 組合邏輯：計算當前幀的球心位置與半徑
    // ------------------------------------------------------------------------
    always_comb begin
        // 好球帶目標點（將 aim_x, aim_y 0~31 映射到 320±48, 275±48）
        pitch_target_x = $signed(ZONE_CENTER_X) + (($signed({1'b0, cur_aim_x}) - 11'sd16) * 11'sd3);
        pitch_target_y = $signed(ZONE_CENTER_Y) + (($signed({1'b0, cur_aim_y}) - 11'sd16) * 11'sd3);

        // 晚期急墜因子：t^2 * (60 - t)
        // 前段平飛像直球，t=40 達峰值，最後急墜進目標點
        split_drop = $signed({18'd0, pitch_progress}) *
                     $signed({18'd0, pitch_progress}) *
                     $signed(24'd60 - {18'd0, pitch_progress});

        pitch_break_x = 11'sd0;
        pitch_break_y = 11'sd0;
        case (cur_pitch_type)
            PITCH_4SEAM: begin
                // 直球：筆直進壘
                pitch_break_x = 11'sd0;
                pitch_break_y = 11'sd0;
            end
            PITCH_CURVE: begin
                // 滑球（打者視角往右下急墜：中段先偏左上）
                pitch_break_x = -(split_drop >>> 10);
                pitch_break_y = -(split_drop >>> 10);
            end
            PITCH_SPLIT: begin
                // 指叉球（垂直急墜：中段先偏上）
                pitch_break_x = 11'sd0;
                pitch_break_y = -(split_drop >>> 9);
            end
            PITCH_SINKER: begin
                // 伸卡球（打者視角往左下急墜：中段先偏右上）
                pitch_break_x =  (split_drop >>> 10);
                pitch_break_y = -(split_drop >>> 10);
            end
            default: begin
                pitch_break_x = 11'sd0;
                pitch_break_y = 11'sd0;
            end
        endcase

        // 線性基底位移
        pitch_delta_x = pitch_target_x - PITCH_START_X;
        pitch_delta_y = pitch_target_y - PITCH_START_Y;
        progress_wide = $signed({13'd0, pitch_progress});
        pitch_dx = (pitch_delta_x * progress_wide) / 19'sd60;
        pitch_dy = (pitch_delta_y * progress_wide) / 19'sd60;
    end

    // ------------------------------------------------------------------------
    // 2. 循序邏輯：更新進度與輸出暫存
    // ------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst || pitch_reset) begin
            delay_cnt      <= 8'd0;
            pitch_progress <= 6'd0;
            waiting_delay  <= 1'b0;
            pitch_active   <= 1'b0;
            pitch_done     <= 1'b0;
            cur_pitch_type <= PITCH_4SEAM;
            cur_aim_x      <= 5'd16;
            cur_aim_y      <= 5'd16;
            ball_x         <= $signed(PITCH_START_X);
            ball_y         <= $signed(PITCH_START_Y);
            ball_r         <= 5'd2;
        end else begin
            pitch_done <= 1'b0;

            // 收到投球啟動訊號，鎖存球種與目標落點
            if (pitch_start && !waiting_delay && !pitch_active) begin
                cur_pitch_type <= pitch_type;
                cur_aim_x      <= aim_x;
                cur_aim_y      <= aim_y;
                delay_cnt      <= 8'd0;
                pitch_progress <= 6'd0;
                ball_x         <= $signed(PITCH_START_X);
                ball_y         <= $signed(PITCH_START_Y);
                ball_r         <= 5'd2;

                if (PITCH_DELAY_FRAMES > 0) begin
                    waiting_delay <= 1'b1;
                    pitch_active  <= 1'b0;
                end else begin
                    waiting_delay <= 1'b0;
                    pitch_active  <= 1'b1;
                end
            end else if (frame_tick) begin
                if (waiting_delay) begin
                    if (delay_cnt < PITCH_DELAY_FRAMES - 1) begin
                        delay_cnt <= delay_cnt + 8'd1;
                    end else begin
                        waiting_delay  <= 1'b0;
                        pitch_active   <= 1'b1;
                        pitch_progress <= 6'd1;
                    end
                end else if (pitch_active) begin
                    if (pitch_progress < PITCH_TRAVEL_FRAMES) begin
                        pitch_progress <= pitch_progress + 6'd1;
                        ball_x         <= $signed(PITCH_START_X) + pitch_dx[10:0] + pitch_break_x;
                        ball_y         <= $signed(PITCH_START_Y) + pitch_dy[10:0] + pitch_break_y;
                        ball_r         <= 5'd2 + (pitch_progress / 6'd10);
                    end else begin
                        ball_x       <= pitch_target_x;
                        ball_y       <= pitch_target_y;
                        ball_r       <= 5'd8;
                        pitch_active <= 1'b0;
                        pitch_done   <= 1'b1;
                    end
                end
            end
        end
    end

endmodule