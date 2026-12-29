module trajectory_batter (
    input logic                clk_25m, 
    input logic                rst, 
    input logic                tick_60hz, 
    input logic                pitch_start, 
    input logic                pitch_reset,
    input logic         [1:0]  pitch_type, 
    input logic         [4:0]  aim_x, 
    input logic         [4:0]  aim_y,

    output logic signed [10:0] ball_x, 
    output logic signed [10:0] ball_y, 
    output logic        [4:0]  ball_r,
    output logic               pitch_active, 
    output logic               pitch_done
);  
    parameter integer PITCH_FRAMES = 64; 
    parameter signed [10:0] PITCH_START_X = 11'sd300, PITCH_START_Y = 11'sd152;
    localparam signed [10:0] ZONE_CX = 11'sd314, ZONE_CY = 11'sd255;

    logic [6:0] frame_cnt; 
    logic [1:0] cur_pitch_type; 
    logic [4:0] cur_aim_x, cur_aim_y;
    logic signed [10:0] target_x, target_y, break_x, break_y;
    logic signed [23:0] split_drop; 
    logic signed [18:0] dx, dy, delta_x, delta_y, progress_wide;

    always_comb begin
        target_x = $signed(ZONE_CX) - (($signed({1'b0, cur_aim_x}) - 11'sd16) <<< 3);
        target_y = $signed(ZONE_CY) + (($signed({1'b0, cur_aim_y}) - 11'sd16) <<< 3);
        split_drop = $signed({1'b0, frame_cnt}) * $signed({1'b0, frame_cnt}) * $signed(7'd64 - frame_cnt);
        case (cur_pitch_type)
            2'd1: begin 
                break_x = -(split_drop >>> 9); 
                break_y = -(split_drop >>> 10); 
            end
            2'd2: begin 
                break_x = 11'sd0; 
                break_y = -(split_drop >>> 9); 
            end
            2'd3: begin 
                break_x = (split_drop >>> 9); 
                break_y = -(split_drop >>> 10); 
            end
            default: begin 
                break_x = 11'sd0; 
                break_y = 11'sd0; 
            end
        endcase
        delta_x = target_x - $signed(PITCH_START_X); 
        delta_y = target_y - $signed(PITCH_START_Y);
        progress_wide = $signed({12'd0, frame_cnt});
        dx = (delta_x * progress_wide) >>> 6; 
        dy = (delta_y * progress_wide) >>> 6;
    end

    always_ff @(posedge clk_25m) begin
        if (rst || pitch_reset) begin
            frame_cnt <= 7'd0; 
            pitch_active <= 1'b0; 
            pitch_done <= 1'b0;
            cur_pitch_type <= 2'd0; 
            cur_aim_x <= 5'd16; 
            cur_aim_y <= 5'd16; 
            ball_x <= PITCH_START_X; 
            ball_y <= PITCH_START_Y; 
            ball_r <= 5'd6;
        end else begin
            pitch_done <= 1'b0;
            if (pitch_start && !pitch_active) begin
                cur_pitch_type <= pitch_type; 
                cur_aim_x <= aim_x; 
                cur_aim_y <= aim_y; 
                frame_cnt <= 7'd1;
                ball_x <= PITCH_START_X; 
                ball_y <= PITCH_START_Y; 
                ball_r <= 5'd6;
                pitch_active <= 1'b1;
            end else if (pitch_active && tick_60hz) begin
                if (frame_cnt < PITCH_FRAMES) begin
                    frame_cnt <= frame_cnt + 7'd1;
                    ball_x <= PITCH_START_X + dx[10:0] + break_x;
                    ball_y <= PITCH_START_Y + dy[10:0] + break_y;
                    ball_r <= 5'd6 + (frame_cnt >> 3);
                end else begin 
                    ball_x <= target_x; 
                    ball_y <= target_y; 
                    ball_r <= 5'd14; 
                    pitch_active <= 1'b0; 
                    pitch_done <= 1'b1; 
                end
            end
        end
    end
endmodule
