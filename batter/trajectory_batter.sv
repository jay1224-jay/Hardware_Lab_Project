module trajectory_batter #(
    parameter integer ZONE_CENTER_X = 314, 
    parameter integer ZONE_CENTER_Y = 255,
    parameter integer PITCH_START_X = 300, 
    parameter integer PITCH_START_Y = 152,
    parameter integer PITCH_DELAY_FRAMES = 180, 
    parameter integer PITCH_TRAVEL_FRAMES = 64
) (
    input logic clk, 
    input logic rst, 
    input logic frame_tick, 
    input logic pitch_start, 
    input logic pitch_reset,
    input logic [1:0] pitch_type, 
    input logic [4:0] aim_x, 
    input logic [4:0] aim_y,
    output logic signed [10:0] ball_x, 
    output logic signed [10:0] ball_y, 
    output logic [4:0] ball_r,
    output logic pitch_active, 
    output logic pitch_done
);
    logic [7:0] delay_cnt; 
    logic [6:0] pitch_progress; 
    logic waiting_delay; 
    logic [1:0] cur_pitch_type; 
    logic [4:0] cur_aim_x, cur_aim_y;
    logic signed [10:0] pitch_target_x, pitch_target_y, pitch_break_x, pitch_break_y;
    logic signed [23:0] split_drop; 
    logic signed [18:0] pitch_dx, pitch_dy, pitch_delta_x, pitch_delta_y, progress_wide;

    always_comb begin
        pitch_target_x = $signed(ZONE_CENTER_X) - (($signed({1'b0, cur_aim_x}) - 11'sd16) <<< 3);
        pitch_target_y = $signed(ZONE_CENTER_Y) + (($signed({1'b0, cur_aim_y}) - 11'sd16) <<< 3);
        split_drop = $signed({1'b0, pitch_progress}) * $signed({1'b0, pitch_progress}) * $signed(7'd64 - pitch_progress);
        case (cur_pitch_type)
            2'd1: begin 
                pitch_break_x = -(split_drop >>> 9); 
                pitch_break_y = -(split_drop >>> 10); 
            end
            2'd2: begin 
                pitch_break_x = 11'sd0; 
                pitch_break_y = -(split_drop >>> 9); 
            end
            2'd3: begin 
                pitch_break_x =  (split_drop >>> 9); 
                pitch_break_y = -(split_drop >>> 10); 
            end
            default: begin 
                pitch_break_x = 11'sd0; 
                pitch_break_y = 11'sd0; 
            end
        endcase
        pitch_delta_x = pitch_target_x - $signed(PITCH_START_X); 
        pitch_delta_y = pitch_target_y - $signed(PITCH_START_Y);
        progress_wide = $signed({12'd0, pitch_progress});
        pitch_dx = (pitch_delta_x * progress_wide) >>> 6; 
        pitch_dy = (pitch_delta_y * progress_wide) >>> 6;
    end

    always_ff @(posedge clk) begin
        if (rst || pitch_reset) begin
            delay_cnt <= 8'd0; 
            pitch_progress <= 7'd0; 
            waiting_delay <= 1'b0; 
            pitch_active <= 1'b0; 
            pitch_done <= 1'b0;
            cur_pitch_type <= 2'd0; 
            cur_aim_x <= 5'd16; 
            cur_aim_y <= 5'd16; 
            ball_x <= $signed(PITCH_START_X); 
            ball_y <= $signed(PITCH_START_Y); 
            ball_r <= 5'd6;
        end else begin
            pitch_done <= 1'b0;
            if (pitch_start && !waiting_delay && !pitch_active) begin
                cur_pitch_type <= pitch_type; 
                cur_aim_x <= aim_x; 
                cur_aim_y <= aim_y; 
                delay_cnt <= 8'd0; 
                pitch_progress <= 7'd0;
                ball_x <= $signed(PITCH_START_X); 
                ball_y <= $signed(PITCH_START_Y); 
                ball_r <= 5'd6;
                waiting_delay <= (PITCH_DELAY_FRAMES > 0); 
                pitch_active <= (PITCH_DELAY_FRAMES == 0);
            end else if (frame_tick) begin
                if (waiting_delay) begin
                    if (delay_cnt < PITCH_DELAY_FRAMES - 1) delay_cnt <= delay_cnt + 8'd1;
                    else begin 
                        waiting_delay <= 1'b0; 
                        pitch_active <= 1'b1; 
                        pitch_progress <= 7'd1; 
                    end
                end else if (pitch_active) begin
                    if (pitch_progress < PITCH_TRAVEL_FRAMES) begin
                        pitch_progress <= pitch_progress + 7'd1;
                        ball_x <= $signed(PITCH_START_X) + pitch_dx[10:0] + pitch_break_x;
                        ball_y <= $signed(PITCH_START_Y) + pitch_dy[10:0] + pitch_break_y;
                        ball_r <= 5'd6 + (pitch_progress >> 3);
                    end else begin 
                        ball_x <= pitch_target_x; 
                        ball_y <= pitch_target_y; 
                        ball_r <= 5'd14; 
                        pitch_active <= 1'b0; 
                        pitch_done <= 1'b1; 
                    end
                end
            end
        end
    end
endmodule