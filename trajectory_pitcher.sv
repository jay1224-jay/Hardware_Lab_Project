module trajectory_test (
    input  logic               clk,
    input  logic               rst,
    input  logic               frame_tick,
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
    parameter integer PITCH_FRAMES = 64;

    parameter signed [10:0] PITCH_START_X = 11'sd178;
    parameter signed [10:0] PITCH_START_Y = 11'sd192;

    localparam signed [10:0] ZONE_CX = 11'sd367;
    localparam signed [10:0] ZONE_CY = 11'sd250;

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1; // 滑球（左下斜向急墜）
    localparam logic [1:0] PITCH_SPLIT  = 2'd2; // 指叉球（垂直急墜）
    localparam logic [1:0] PITCH_SINKER = 2'd3; // 伸卡球（右下斜向急墜）

    logic [6:0]         frame_cnt;
    logic signed [10:0] target_x, target_y;
    logic [1:0]         cur_pitch_type;

    logic signed [10:0] break_x, break_y;
    logic signed [23:0] split_drop;
    logic signed [18:0] dx, dy;
    logic signed [18:0] delta_x, delta_y;
    logic signed [18:0] frame_progress_wide;

    always_comb begin
        target_x = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 1);
        target_y = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 1);

        // 晚期急墜因子：t^2 * (64 - t)
        split_drop = $signed({17'd0, frame_cnt}) *
                     $signed({17'd0, frame_cnt}) *
                     $signed(24'd64 - {17'd0, frame_cnt});

        break_x = 11'sd0;
        break_y = 11'sd0;
        case (cur_pitch_type)
            PITCH_4SEAM: begin
                break_x = 11'sd0;
                break_y = 11'sd0;
            end
            PITCH_CURVE: begin
                // 滑球：中段偏右上，最後往「左下」斜線急墜進準心
                break_x =  (split_drop >>> 11);
                break_y = -(split_drop >>> 11);
            end
            PITCH_SPLIT: begin
                // 指叉球：前段像直球，最後垂直急墜進準心
                break_x = 11'sd0;
                break_y = -(split_drop >>> 10);
            end
            PITCH_SINKER: begin
                // 伸卡球：中段偏左上，最後往「右下」斜線急墜進準心
                break_x = -(split_drop >>> 11);
                break_y = -(split_drop >>> 11);
            end
            default: begin
                break_x = 11'sd0;
                break_y = 11'sd0;
            end
        endcase

        delta_x = target_x - PITCH_START_X;
        delta_y = target_y - PITCH_START_Y;
        frame_progress_wide = $signed({12'd0, frame_cnt});
        dx = (delta_x * frame_progress_wide) >>> 6;
        dy = (delta_y * frame_progress_wide) >>> 6;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            frame_cnt      <= 7'd0;
            ball_x         <= PITCH_START_X;
            ball_y         <= PITCH_START_Y;
            ball_r         <= 6'd12;
            pitch_active   <= 1'b0;
            pitch_done     <= 1'b0;
            cur_pitch_type <= PITCH_4SEAM;
        end else begin
            pitch_done <= 1'b0;

            if (pitch_start && !pitch_active) begin
                pitch_active   <= 1'b1;
                frame_cnt      <= 7'd1; // 直接從 t=1 開始，減少在出手點多停 1 幀
                cur_pitch_type <= pitch_type;
                ball_x         <= PITCH_START_X;
                ball_y         <= PITCH_START_Y;
                ball_r         <= 6'd12;
            end else if (pitch_active && frame_tick) begin
                if (frame_cnt < PITCH_FRAMES) begin
                    frame_cnt <= frame_cnt + 7'd1;
                    ball_x    <= PITCH_START_X + dx[10:0] + break_x;
                    ball_y    <= PITCH_START_Y + dy[10:0] + break_y;
                    ball_r    <= 6'd12 - (frame_cnt >> 3);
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