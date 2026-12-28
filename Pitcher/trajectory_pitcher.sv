module trajectory_pitcher (
    input  logic              clk_25m, 
    input  logic              rst, 
    input  logic              tick_60hz, 
    input  logic              pitch_start,
    input  logic        [1:0] pitch_type, 
    input  logic        [4:0] aim_x, 
    input  logic        [4:0] aim_y,
    
    output logic signed [10:0] ball_x, 
    output logic signed [10:0] ball_y, 
    output logic        [5:0]  ball_r,
    output logic               pitch_active, 
    output logic               pitch_done,
    output logic signed [10:0] trail_x [0:15], 
    output logic signed [10:0] trail_y [0:15], 
    output logic        [15:0] trail_valid
);
    parameter integer PITCH_FRAMES = 64; 
    parameter signed [10:0] PITCH_START_X = 11'sd230, PITCH_START_Y = 11'sd145;
    localparam signed [10:0] ZONE_CX = 11'sd367, ZONE_CY = 11'sd250;
    logic [6:0] frame_cnt; 
    logic signed [10:0] target_x, target_y, break_x, break_y; 
    logic [1:0] cur_pitch_type;
    logic signed [23:0] split_drop; 
    logic signed [18:0] dx, dy;

    always_comb begin
        target_x = ZONE_CX + (($signed({1'b0, aim_x}) - 11'sd16) <<< 2);
        target_y = ZONE_CY + (($signed({1'b0, aim_y}) - 11'sd16) <<< 2);
        split_drop = $signed({1'b0, frame_cnt}) * $signed({1'b0, frame_cnt}) * $signed(7'd64 - frame_cnt);
        case (cur_pitch_type)
            2'd1: begin 
                break_x = (split_drop >>> 10); 
                break_y = -(split_drop >>> 11); 
            end
            2'd2: begin 
                break_x = 11'sd0; 
                break_y = -(split_drop >>> 10); 
            end
            2'd3: begin 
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

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            frame_cnt <= 7'd0; 
            ball_x <= PITCH_START_X; 
            ball_y <= PITCH_START_Y; 
            ball_r <= 6'd12; 
            pitch_active <= 1'b0; 
            pitch_done <= 1'b0; 
            cur_pitch_type <= 2'd0; 
            trail_valid <= 16'd0;
            for (integer i = 0; i < 16; i = i + 1) begin 
                trail_x[i] <= 11'sd0; 
                trail_y[i] <= 11'sd0; 
            end
        end else begin
            pitch_done <= 1'b0;
            if (pitch_start && !pitch_active) begin
                pitch_active <= 1'b1; 
                frame_cnt <= 7'd1; 
                cur_pitch_type <= pitch_type; 
                ball_x <= PITCH_START_X; 
                ball_y <= PITCH_START_Y; 
                ball_r <= 6'd12; 
                trail_valid <= 16'd0;
            end else if (pitch_active && tick_60hz) begin
                if (frame_cnt < PITCH_FRAMES) begin
                    frame_cnt <= frame_cnt + 7'd1;
                    ball_x <= PITCH_START_X + dx[10:0] + break_x; 
                    ball_y <= PITCH_START_Y + dy[10:0] + break_y; 
                    ball_r <= 6'd12 - (frame_cnt >> 3);
                    if (frame_cnt >= 7'd4 && frame_cnt[1:0] == 2'd0) begin
                        trail_x[frame_cnt[5:2] - 4'd1] <= PITCH_START_X + dx[10:0] + break_x;
                        trail_y[frame_cnt[5:2] - 4'd1] <= PITCH_START_Y + dy[10:0] + break_y;
                        trail_valid[frame_cnt[5:2] - 4'd1] <= 1'b1;
                    end
                end else begin 
                    ball_x <= target_x; 
                    ball_y <= target_y; 
                    pitch_active <= 1'b0; 
                    pitch_done <= 1'b1; 
                end
            end
        end
    end
endmodule