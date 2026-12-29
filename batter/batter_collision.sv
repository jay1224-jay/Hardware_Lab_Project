module batter_collision #(
    parameter integer BAT_WIDTH = 150, 
    parameter integer BAT_HEIGHT = 15, 
    parameter integer HITTABLE_PERCENT = 60,
    parameter integer SWING_WINDOW_START_MS = 750, 
    parameter integer SWING_WINDOW_END_MS = 1250, 
    parameter integer MISS_FRAMES = 12
) (
    input logic pclk, 
    input logic reset, 
    input logic swing_pulse, 
    input logic scene2, 
    input logic frame_end,
    input logic [9:0] ball_x, 
    input logic [9:0] ball_y, 
    input logic [4:0] ball_radius, 
    input logic [10:0] pitch_time_ms,
    input logic [9:0] bat_x, 
    input logic [8:0] bat_y,
    output logic hit_pulse, 
    output logic miss_pulse, 
    output logic [2:0] hit_direction, 
    output logic [1:0] hit_type
);
    logic ball_hits_bat, miss_pending, pitch_resolved; 
    logic [3:0] miss_frame_count;
    localparam integer HITTABLE_WIDTH = (BAT_WIDTH * HITTABLE_PERCENT) / 100;
    localparam integer HIT_PART_WIDTH = HITTABLE_WIDTH / 5;

    always_comb begin
        ball_hits_bat = (pitch_time_ms != 0) && (ball_x + ball_radius >= bat_x) && (ball_x <= bat_x + HITTABLE_WIDTH + ball_radius) &&
                        (ball_y + ball_radius >= bat_y) && (ball_y <= bat_y + BAT_HEIGHT + ball_radius);
    end

    always_ff @(posedge pclk) begin
        if (reset) begin 
            hit_pulse <= 1'b0; 
            miss_pulse <= 1'b0; 
            miss_pending <= 1'b0; 
            pitch_resolved <= 1'b0; 
            miss_frame_count <= 4'd0; 
            hit_direction <= 3'd2; 
            hit_type <= 2'd1; 
        end else begin
            hit_pulse <= 1'b0; 
            miss_pulse <= 1'b0;
            if (pitch_time_ms < 11'd100) pitch_resolved <= 1'b0;
            if (scene2) begin 
                miss_pending <= 1'b0; 
                pitch_resolved <= 1'b0; 
                miss_frame_count <= 4'd0; 
            end else begin
                if (!pitch_resolved && !miss_pending) begin
                    if (swing_pulse) begin
                        if (ball_hits_bat && (pitch_time_ms >= SWING_WINDOW_START_MS) && (pitch_time_ms <= SWING_WINDOW_END_MS)) begin
                            hit_pulse <= 1'b1; pitch_resolved <= 1'b1;
                            if (ball_x < bat_x + HIT_PART_WIDTH) hit_direction <= 3'd0;
                            else if (ball_x < bat_x + 2 * HIT_PART_WIDTH) hit_direction <= 3'd1;
                            else if (ball_x < bat_x + 3 * HIT_PART_WIDTH) hit_direction <= 3'd2;
                            else if (ball_x < bat_x + 4 * HIT_PART_WIDTH) hit_direction <= 3'd3;
                            else hit_direction <= 3'd4;
                            if (pitch_time_ms < 11'd920) hit_type <= 2'd2;
                            else if (pitch_time_ms <= 11'd1080) hit_type <= 2'd1;
                            else hit_type <= 2'd0;
                        end else begin 
                            miss_pending <= 1'b1; 
                            pitch_resolved <= 1'b1; 
                            miss_frame_count <= 4'd0; 
                        end
                    end else if (pitch_time_ms > SWING_WINDOW_END_MS) begin 
                        miss_pending <= 1'b1; 
                        pitch_resolved <= 1'b1; 
                        miss_frame_count <= 4'd0; 
                    end
                end
                if (miss_pending && frame_end) begin
                    if (miss_frame_count == MISS_FRAMES - 1) begin 
                        miss_pulse <= 1'b1; 
                        miss_pending <= 1'b0; 
                        pitch_resolved <= 1'b1; 
                        miss_frame_count <= 4'd0; 
                    end else miss_frame_count <= miss_frame_count + 1'b1;
                end
            end
        end
    end
endmodule