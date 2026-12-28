module vga_render #(
    // Packed from palette entry 15 down to 0; entry 0 occupies the low bits.
    parameter logic [191:0] BAT_UI_PALETTE = {
        12'h001, 12'h012, 12'h112, 12'h131,
        12'h132, 12'h134, 12'h142, 12'h333,
        12'h853, 12'hA64, 12'h784, 12'hB74,
        12'hC75, 12'h794, 12'h9A6, 12'hEED
    }
) (
    input  logic        pclk,
    input  logic        reset,
    input  logic        valid,
    input  logic [9:0]  h_cnt,
    input  logic [9:0]  v_cnt,
    input  logic [9:0]  ball_x,
    input  logic [9:0]  ball_y,
    input  logic [10:0] pitch_time_ms,
    input  logic [8:0]  image_x,
    input  logic [7:0]  image_y,
    input  logic [4:0]  aim_x,
    input  logic [4:0]  aim_y,
    input  logic        scene2,
    input  logic        debug_mode,
    input  logic        swing_pulse,
    input  logic        bat_hollow,
    output logic        hit_pulse,
    output logic        miss_pulse,
    output logic [3:0]  vga_r,
    output logic [3:0]  vga_g,
    output logic [3:0]  vga_b
);

    localparam integer CANVAS_W = 640;
    localparam integer CANVAS_H = 480;
    localparam integer HIT_IMAGE_W = 200;
    localparam integer HIT_IMAGE_H = 150;
    localparam integer IMAGE_W = 150;
    localparam integer BAT_BITMAP_H = 15;
    localparam integer IMAGE_H = (BAT_BITMAP_H * 5 + 3) / 4;
    localparam integer HITTABLE_PERCENT = 60;
    localparam integer HITTABLE_WIDTH = (IMAGE_W * HITTABLE_PERCENT) / 100;
    localparam integer DEBUG_TRACE_POINTS = 17;
    localparam integer ZONE_CENTER_X = 320;
    localparam integer ZONE_CENTER_Y = 275;
    localparam integer ZONE_SIZE = 110;
    localparam integer ZONE_BORDER = 4;
    localparam integer BALL_RADIUS = 4;
    localparam integer BALL_HIT_START_Y = 390;
    localparam integer BALL_FLIGHT_END_Y = 220;
    localparam logic [1:0] HIT_LEFT = 2'd0;
    localparam logic [1:0] HIT_STRAIGHT = 2'd1;
    localparam logic [1:0] HIT_RIGHT = 2'd2;

    logic [9:0] canvas_x;
    logic [8:0] canvas_y;
    logic [9:0] object_x;
    logic [8:0] object_y;
    logic [11:0] bat_addr;
    logic [11:0] bat_pixel;
    logic [14:0] hit_image_addr;
    logic [11:0] hit_image_pixel;
    logic [18:0] background_addr;
    logic [3:0] background_index;
    logic [11:0] background_color;
    logic [9:0] ball_dx;
    logic [9:0] ball_dy;
    logic [9:0] ball_center_x;
    logic [9:0] ball_center_y;
    logic [3:0] ball_radius;
    logic [3:0] ball_row_half_width;
    logic [7:0] ball_progress = 8'd0;
    logic [20:0] ball_distance_squared;
    logic [7:0] ball_radius_squared;
    logic [9:0] debug_marker_inner_radius;
    logic [9:0] debug_marker_outer_radius;
    logic [9:0] aim_marker_x;
    logic [8:0] aim_marker_y;
    logic [17:0] flight_x_product;
    logic signed [19:0] flight_y_product;
    logic [11:0] ball_shrink_product;
    logic [15:0] ball_curve_product;
    logic [9:0] flight_start_x;
    logic [9:0] flight_start_y;
    logic [9:0] flight_end_x;
    logic [9:0] flight_x_delta;
    logic signed [10:0] flight_y_delta;
    logic signed [10:0] flight_y_linear;
    logic signed [10:0] flight_y_value;
    logic [8:0] flight_curve_height;
    logic [9:0] flight_ball_x;
    logic [9:0] flight_ball_y;
    logic [1:0] hit_direction;
    logic [1:0] flight_direction;
    logic in_canvas;
    logic in_ball;
    logic in_hit_image;
    logic in_debug_hittable_region;
    logic in_debug_hittable_outline;
    logic in_debug_ball_marker;
    logic in_debug_aim_marker;
    logic in_debug_ball_red;
    logic in_debug_path_trace;
    logic zone_border;
    logic in_object;
    logic background_valid_q;
    logic hit_image_q;
    logic zone_border_q;
    logic in_ball_q;
    logic in_object_q;
    logic bat_hollow_q;
    logic debug_mode_q;
    logic debug_hittable_q;
    logic debug_hittable_outline_q;
    logic debug_ball_marker_q;
    logic debug_aim_marker_q;
    logic debug_ball_red_q;
    logic debug_path_trace_q;
    logic frame_end;
    logic [9:0] trace_dx, trace_dy;
    logic [4:0] trajectory_trace_count;
    logic trajectory_trace_complete;
    logic [9:0] trajectory_trace_x [0:DEBUG_TRACE_POINTS-1];
    logic [9:0] trajectory_trace_y [0:DEBUG_TRACE_POINTS-1];
    integer trace_pixel_index;
    integer trace_store_index;

    assign frame_end = valid && (h_cnt == CANVAS_W - 1) &&
                       (v_cnt == CANVAS_H - 1);

    blk_mem_bat_ui batter_background (
        .clka(pclk),
        .wea(1'b0),
        .addra(background_addr),
        .dina(4'd0),
        .douta(background_index)
    );

    blk_mem_bat batter_image (
        .clka(pclk),
        .wea(1'b0),
        .addra(bat_addr),
        .dina(12'h000),
        .douta(bat_pixel)
    );

    blk_mem_bat_hit hit_background (
        .clka(pclk),
        .wea(1'b0),
        .addra(hit_image_addr),
        .dina(12'h000),
        .douta(hit_image_pixel)
    );

    always_comb begin
        // Render on the native 640x480 raster; joystick positions are 320x240.
        canvas_x = h_cnt;
        canvas_y = v_cnt[8:0];
        in_canvas = (canvas_x < CANVAS_W) && (canvas_y < CANVAS_H);
        object_x = {image_x, 1'b0};
        object_y = {image_y, 1'b0};
        // The indexed BRAM stores one 4-bit palette index per 640x480 pixel.
        background_addr = (canvas_y * 19'd640) + canvas_x;
        // Scale the 200x150 hit image across the full 640x480 raster.
        in_hit_image = scene2 && valid && in_canvas;
        hit_image_addr = 15'd0;
        if (in_hit_image)
            hit_image_addr = ((canvas_y * HIT_IMAGE_H) / CANVAS_H) * HIT_IMAGE_W +
                             ((canvas_x * HIT_IMAGE_W) / CANVAS_W);
        bat_addr = 12'd0;
        if ((canvas_x >= object_x) && (canvas_x < object_x + IMAGE_W) &&
            (canvas_y >= object_y) && (canvas_y < object_y + IMAGE_H))
            bat_addr = (((canvas_y - object_y) * BAT_BITMAP_H) / IMAGE_H) * IMAGE_W +
                       (IMAGE_W - 1 - canvas_x + object_x);
        zone_border =
            (canvas_x >= ZONE_CENTER_X - ZONE_SIZE / 2) &&
            (canvas_x < ZONE_CENTER_X + ZONE_SIZE / 2) &&
            (canvas_y >= ZONE_CENTER_Y - ZONE_SIZE / 2) &&
            (canvas_y < ZONE_CENTER_Y + ZONE_SIZE / 2) &&
            ((canvas_x < ZONE_CENTER_X - ZONE_SIZE / 2 + ZONE_BORDER) ||
             (canvas_x >= ZONE_CENTER_X + ZONE_SIZE / 2 - ZONE_BORDER) ||
             (canvas_y < ZONE_CENTER_Y - ZONE_SIZE / 2 + ZONE_BORDER) ||
             (canvas_y >= ZONE_CENTER_Y + ZONE_SIZE / 2 - ZONE_BORDER));
                aim_marker_x = ZONE_CENTER_X - ZONE_SIZE / 2 +
                                             (({5'd0, aim_x} * (ZONE_SIZE - 1)) / 31);
                aim_marker_y = ZONE_CENTER_Y - ZONE_SIZE / 2 +
                                             (({5'd0, aim_y} * (ZONE_SIZE - 1)) / 31);
                in_debug_aim_marker = debug_mode && !scene2 && valid &&
                                                            (canvas_x >= aim_marker_x - 10'd4) &&
                                                            (canvas_x <= aim_marker_x + 10'd4) &&
                                                            (canvas_y >= aim_marker_y - 9'd4) &&
                                                            (canvas_y <= aim_marker_y + 9'd4) &&
                                                            (((canvas_x >= aim_marker_x - 10'd1) &&
                                                                (canvas_x <= aim_marker_x + 10'd1)) ||
                                                             ((canvas_y >= aim_marker_y - 9'd1) &&
                                                                (canvas_y <= aim_marker_y + 9'd1)));
        ball_curve_product = {8'd0, ball_progress} *
                             {8'd0, (8'd255 - ball_progress)};
        ball_shrink_product = {4'd0, ball_progress} * 4'd9;
        case (flight_direction)
            HIT_LEFT: flight_end_x = 10'd120;
            HIT_STRAIGHT: flight_end_x = 10'd320;
            HIT_RIGHT: flight_end_x = 10'd520;
            default: flight_end_x = 10'd320;
        endcase
        if (flight_end_x >= flight_start_x)
            flight_x_delta = flight_end_x - flight_start_x;
        else
            flight_x_delta = flight_start_x - flight_end_x;
        flight_x_product = {10'd0, ball_progress} * {8'd0, flight_x_delta};
        flight_y_delta = BALL_FLIGHT_END_Y - $signed({1'b0, flight_start_y});
        flight_y_product =
            $signed({{9{flight_y_delta[10]}}, flight_y_delta}) *
            $signed({12'd0, ball_progress});
        flight_y_linear = $signed({1'b0, flight_start_y}) +
                          (flight_y_product >>> 8);
        flight_curve_height = ball_curve_product[14:7];
        flight_y_value = flight_y_linear - $signed({2'd0, flight_curve_height});
        if (ball_progress == 8'hFF) begin
            flight_ball_x = flight_end_x;
            flight_ball_y = BALL_FLIGHT_END_Y;
        end else begin
            if (flight_end_x >= flight_start_x)
                flight_ball_x = flight_start_x + flight_x_product[17:8];
            else
                flight_ball_x = flight_start_x - flight_x_product[17:8];
            flight_ball_y = flight_y_value[9:0];
        end
        ball_center_x = scene2 ? flight_ball_x : ball_x;
        ball_center_y = scene2 ? flight_ball_y : ball_y;
        if (scene2) begin
            ball_radius = 4'd12 - ball_shrink_product[11:8];
        end else begin
            ball_radius = BALL_RADIUS;
            if (pitch_time_ms >= 11'd1000)
                ball_radius = 4'd12;
            else if (pitch_time_ms >= 11'd875)
                ball_radius = 4'd11;
            else if (pitch_time_ms >= 11'd750)
                ball_radius = 4'd10;
            else if (pitch_time_ms >= 11'd625)
                ball_radius = 4'd9;
            else if (pitch_time_ms >= 11'd500)
                ball_radius = 4'd8;
            else if (pitch_time_ms >= 11'd375)
                ball_radius = 4'd7;
            else if (pitch_time_ms >= 11'd250)
                ball_radius = 4'd6;
            else if (pitch_time_ms >= 11'd125)
                ball_radius = 4'd5;
        end
        ball_dx = (canvas_x >= ball_center_x) ?
                  canvas_x - ball_center_x : ball_center_x - canvas_x;
        ball_dy = (canvas_y >= ball_center_y) ?
                  canvas_y - ball_center_y : ball_center_y - canvas_y;
        ball_distance_squared =
            ({11'd0, ball_dx} * {11'd0, ball_dx}) +
            ({11'd0, ball_dy} * {11'd0, ball_dy});
        ball_radius_squared = {4'd0, ball_radius} * {4'd0, ball_radius};
        case (ball_dy)
            10'd0: ball_row_half_width = 4'd8;
            10'd1, 10'd2, 10'd3: ball_row_half_width = 4'd7;
            10'd4, 10'd5: ball_row_half_width = 4'd6;
            10'd6: ball_row_half_width = 4'd5;
            10'd7: ball_row_half_width = 4'd3;
            10'd8: ball_row_half_width = 4'd0;
            default: ball_row_half_width = 4'd0;
        endcase
        in_ball = valid && (scene2 || (pitch_time_ms != 0)) &&
                  (ball_distance_squared <= {13'd0, ball_radius_squared});
        in_object = (canvas_x >= object_x) &&
                    (canvas_x < object_x + IMAGE_W) &&
                    (canvas_y >= object_y) &&
                    (canvas_y < object_y + IMAGE_H);

        in_debug_hittable_region = debug_mode && !scene2 && valid &&
                                   (canvas_x >= object_x) &&
                                   (canvas_x < object_x + HITTABLE_WIDTH) &&
                                   (canvas_y >= object_y) &&
                                   (canvas_y < object_y + IMAGE_H);
        in_debug_hittable_outline = in_debug_hittable_region &&
                                    ((canvas_x < object_x + 2) ||
                                     (canvas_x >= object_x + HITTABLE_WIDTH - 2) ||
                                     (canvas_y < object_y + 2) ||
                                     (canvas_y >= object_y + IMAGE_H - 2));

        debug_marker_inner_radius = {6'd0, ball_radius} + 10'd2;
        debug_marker_outer_radius = {6'd0, ball_radius} + 10'd8;
        in_debug_ball_marker = debug_mode && !scene2 && valid &&
                               (pitch_time_ms != 0) &&
                               (((ball_dy <= 10'd1) &&
                                 (ball_dx >= debug_marker_inner_radius) &&
                                 (ball_dx <= debug_marker_outer_radius)) ||
                                ((ball_dx <= 10'd1) &&
                                 (ball_dy >= debug_marker_inner_radius) &&
                                 (ball_dy <= debug_marker_outer_radius)));
        in_debug_ball_red = debug_mode && !scene2 &&
                            (pitch_time_ms >= 11'd900) &&
                            (pitch_time_ms <= 11'd1100);

        in_debug_path_trace = 1'b0;
        trace_dx = 10'd0;
        trace_dy = 10'd0;
        if (debug_mode && scene2 && valid) begin
            for (trace_pixel_index = 0;
                 trace_pixel_index < DEBUG_TRACE_POINTS;
                 trace_pixel_index = trace_pixel_index + 1) begin
                if (trace_pixel_index < trajectory_trace_count) begin
                    trace_dx = (canvas_x >= trajectory_trace_x[trace_pixel_index]) ?
                               canvas_x - trajectory_trace_x[trace_pixel_index] :
                               trajectory_trace_x[trace_pixel_index] - canvas_x;
                    trace_dy = (canvas_y >= trajectory_trace_y[trace_pixel_index]) ?
                               canvas_y - trajectory_trace_y[trace_pixel_index] :
                               trajectory_trace_y[trace_pixel_index] - canvas_y;
                    if ((trace_dx <= 10'd2) && (trace_dy <= 10'd2))
                        in_debug_path_trace = 1'b1;
                end
            end
        end
    end

    always_comb begin
        background_color = BAT_UI_PALETTE[background_index * 12 +: 12];
    end

    always_ff @(posedge pclk) begin
        if (reset) begin
            ball_progress <= 8'd0;
            flight_start_x <= ZONE_CENTER_X;
            flight_start_y <= ZONE_CENTER_Y;
            flight_direction <= HIT_STRAIGHT;
        end else begin
            if (hit_pulse) begin
                flight_start_x <= ball_center_x;
                // The hit scene is a behind-the-plate view, so contact starts near home plate.
                flight_start_y <= BALL_HIT_START_Y;
                flight_direction <= hit_direction;
            end

            if (scene2 && frame_end && (ball_progress != 8'hFF)) begin
                if (ball_progress >= 8'd254)
                    ball_progress <= 8'hFF;
                else
                    ball_progress <= ball_progress + 8'd2;
            end else if (!scene2) begin
                ball_progress <= 8'd0;
            end
        end
    end

    always_ff @(posedge pclk) begin
        if (reset) begin
            trajectory_trace_count <= 5'd0;
            trajectory_trace_complete <= 1'b0;
        end else if (!scene2) begin
            trajectory_trace_count <= 5'd0;
            trajectory_trace_complete <= 1'b0;
        end else if (frame_end && !trajectory_trace_complete &&
                     ((ball_progress[3:0] == 4'd0) ||
                      (ball_progress == 8'hFF))) begin
            for (trace_store_index = DEBUG_TRACE_POINTS - 1;
                 trace_store_index > 0;
                 trace_store_index = trace_store_index - 1) begin
                trajectory_trace_x[trace_store_index] <=
                    trajectory_trace_x[trace_store_index - 1];
                trajectory_trace_y[trace_store_index] <=
                    trajectory_trace_y[trace_store_index - 1];
            end
            trajectory_trace_x[0] <= flight_ball_x;
            trajectory_trace_y[0] <= flight_ball_y;
            if (trajectory_trace_count < DEBUG_TRACE_POINTS)
                trajectory_trace_count <= trajectory_trace_count + 5'd1;
            if (ball_progress == 8'hFF)
                trajectory_trace_complete <= 1'b1;
        end
    end

    batter_collision #(
        .BAT_WIDTH(IMAGE_W),
        .BAT_HEIGHT(IMAGE_H),
        .HITTABLE_PERCENT(HITTABLE_PERCENT)
    ) collision_detector (
        .pclk(pclk),
        .reset(reset),
        .swing_pulse(swing_pulse),
        .scene2(scene2),
        .frame_end(frame_end),
        .ball_x(ball_center_x),
        .ball_y(ball_center_y),
        .ball_radius(ball_radius),
        .pitch_time_ms(pitch_time_ms),
        .bat_x(object_x),
        .bat_y(object_y),
        .hit_pulse(hit_pulse),
        .miss_pulse(miss_pulse),
        .hit_direction(hit_direction)
    );

    // Align dynamic overlays with the synchronous background BRAM pixel.
    always_ff @(posedge pclk) begin
        if (reset) begin
            background_valid_q <= 1'b0;
            hit_image_q <= 1'b0;
            zone_border_q <= 1'b0;
            in_ball_q <= 1'b0;
            in_object_q <= 1'b0;
            bat_hollow_q <= 1'b0;
            debug_mode_q <= 1'b0;
            debug_hittable_q <= 1'b0;
            debug_hittable_outline_q <= 1'b0;
            debug_ball_marker_q <= 1'b0;
            debug_aim_marker_q <= 1'b0;
            debug_ball_red_q <= 1'b0;
            debug_path_trace_q <= 1'b0;
        end else begin
            background_valid_q <= valid && in_canvas;
            hit_image_q <= in_hit_image;
            zone_border_q <= valid && zone_border && !scene2;
            in_ball_q <= in_ball;
            in_object_q <= valid && in_object && !scene2;
            bat_hollow_q <= bat_hollow;
            debug_mode_q <= debug_mode;
            debug_hittable_q <= in_debug_hittable_region;
            debug_hittable_outline_q <= in_debug_hittable_outline;
            debug_ball_marker_q <= in_debug_ball_marker;
            debug_aim_marker_q <= in_debug_aim_marker;
            debug_ball_red_q <= in_debug_ball_red;
            debug_path_trace_q <= in_debug_path_trace;
        end
    end

    // layer hierarchy
    always_comb begin
        vga_r = 4'h0;
        vga_g = 4'h0;
        vga_b = 4'h0;

        if (background_valid_q) begin
            vga_r = background_color[11:8];
            vga_g = background_color[7:4];
            vga_b = background_color[3:0];
        end

        if (zone_border_q) begin
            vga_r = 4'hF;
            vga_g = 4'hF;
            vga_b = 4'hF;
        end

        if (hit_image_q) begin
            vga_r = hit_image_pixel[11:8];
            vga_g = hit_image_pixel[7:4];
            vga_b = hit_image_pixel[3:0];
        end

        if (debug_path_trace_q) begin
            vga_r = 4'h0;
            vga_g = 4'hF;
            vga_b = 4'hF;
        end

        if (in_ball_q) begin
            vga_r = 4'hF;
            vga_g = 4'hF;
            vga_b = 4'hF;
        end

        if (in_object_q) begin
            // White is the bat bitmap's transparent color: keep the prior layer.
            if (bat_pixel != 12'hFFF && bat_pixel != 12'hFFE) begin
                if (bat_hollow_q) begin
                    // Hollow mode: 50% bat color blended with the prior VGA layer.
                    vga_r = ({1'b0, bat_pixel[11:8]} + {1'b0, vga_r}) >> 1;
                    vga_g = ({1'b0, bat_pixel[7:4]} + {1'b0, vga_g}) >> 1;
                    vga_b = ({1'b0, bat_pixel[3:0]} + {1'b0, vga_b}) >> 1;
                end else begin
                    // Solid/hit mode: fully opaque bat bitmap.
                    vga_r = bat_pixel[11:8];
                    vga_g = bat_pixel[7:4];
                    vga_b = bat_pixel[3:0];
                end
            end
        end

        if (debug_hittable_q) begin
            if (debug_hittable_outline_q) begin
                vga_r = 4'h0;
                vga_g = 4'hF;
                vga_b = 4'h0;
            end else if (in_object_q && bat_pixel != 12'hFFF &&
                         bat_pixel != 12'hFFE) begin
                vga_r = vga_r >> 1;
                vga_g = 4'hF;
                vga_b = vga_b >> 1;
            end
        end

        if (debug_mode_q && in_ball_q) begin
            if (debug_ball_red_q) begin
                vga_r = 4'hF;
                vga_g = 4'h0;
                vga_b = 4'h0;
            end else begin
                vga_r = 4'hF;
                vga_g = 4'hF;
                vga_b = 4'hF;
            end
        end

        if (debug_ball_marker_q) begin
            vga_r = 4'h0;
            vga_g = 4'hF;
            vga_b = 4'h0;
        end

        if (debug_aim_marker_q) begin
            vga_r = 4'hF;
            vga_g = 4'hF;
            vga_b = 4'h0;
        end
    end

endmodule