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
    output logic               pitch_done,

    // 軌跡紅點陣列（最多 16 個點）
    output logic signed [10:0] trail_x [0:15],
    output logic signed [10:0] trail_y [0:15],
    output logic [15:0]        trail_valid
);
    parameter integer PITCH_FRAMES = 64;

    // 調整出手點：往中間移動、位置拉高，減少變化球往上飄的視覺錯覺
    parameter signed [10:0] PITCH_START_X = 11'sd230;
    parameter signed [10:0] PITCH_START_Y = 11'sd145;

    localparam signed [10:0] ZONE_CX = 11'sd367;
    localparam signed [10:0] ZONE_CY = 11'sd250;

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1;
    localparam logic [1:0] PITCH_SPLIT  = 2'd2;
    localparam logic [1:0] PITCH_SINKER = 2'd3;

    logic [6:0]         frame_cnt;
    logic signed [10:0] target_x, target_y;
    logic [1:0]         cur_pitch_type;

    logic signed [10:0] break_x, break_y;
    logic signed [23:0] split_drop;
    logic signed [18:0] dx, dy;

    integer i;

    always_comb begin
        // <<< 2 (乘以 4)，可投到好球帶外約 2~3 顆球的壞球範圍
        target_x = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
        target_y = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);

        split_drop = $signed({1'b0, frame_cnt}) * $signed({1'b0, frame_cnt}) * $signed(7'd64 - frame_cnt);

        break_x = 11'sd0;
        break_y = 11'sd0;
        case (cur_pitch_type)
            PITCH_4SEAM: begin
                break_x = 11'sd0;
                break_y = 11'sd0;
            end
            PITCH_CURVE: begin
                break_x =  (split_drop >>> 10);
                break_y = -(split_drop >>> 11);
            end
            PITCH_SPLIT: begin
                break_x = 11'sd0;
                break_y = -(split_drop >>> 10);
            end
            PITCH_SINKER: begin
                break_x = -(split_drop >>> 10);
                break_y = -(split_drop >>> 11);
            end
            default: begin
                break_x = 11'sd0;
                break_y = 11'sd0;
            end
        endcase

        dx = ((target_x - PITCH_START_X) * $signed({1'b0, frame_cnt})) >>> 6;
        dy = ((target_y - PITCH_START_Y) * $signed({1'b0, frame_cnt})) >>> 6;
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
            trail_valid    <= 16'd0;
            for (i = 0; i < 16; i = i + 1) begin
                trail_x[i] <= 11'sd0;
                trail_y[i] <= 11'sd0;
            end
        end else begin
            pitch_done <= 1'b0;

            if (pitch_start && !pitch_active) begin
                pitch_active   <= 1'b1;
                frame_cnt      <= 7'd1;
                cur_pitch_type <= pitch_type;
                ball_x         <= PITCH_START_X;
                ball_y         <= PITCH_START_Y;
                ball_r         <= 6'd12;
                trail_valid    <= 16'd0;
            end else if (pitch_active && frame_tick) begin
                if (frame_cnt < PITCH_FRAMES) begin
                    frame_cnt <= frame_cnt + 7'd1;
                    ball_x    <= PITCH_START_X + dx[10:0] + break_x;
                    ball_y    <= PITCH_START_Y + dy[10:0] + break_y;
                    ball_r    <= 6'd12 - (frame_cnt >> 3);

                    if (frame_cnt >= 7'd4 && frame_cnt[1:0] == 2'd0) begin
                        trail_x[frame_cnt[5:2] - 4'd1]     <= PITCH_START_X + dx[10:0] + break_x;
                        trail_y[frame_cnt[5:2] - 4'd1]     <= PITCH_START_Y + dy[10:0] + break_y;
                        trail_valid[frame_cnt[5:2] - 4'd1] <= 1'b1;
                    end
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
