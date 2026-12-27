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
    input  logic [8:0]  image_x,
    input  logic [7:0]  image_y,
    input  logic        scene2,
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
    localparam integer HIT_IMAGE_X = (CANVAS_W - HIT_IMAGE_W) / 2;
    localparam integer HIT_IMAGE_Y = (CANVAS_H - HIT_IMAGE_H) / 2;
    localparam integer IMAGE_W = 150;
    localparam integer IMAGE_H = 15;
    localparam integer ZONE_CENTER_X = 320;
    localparam integer ZONE_CENTER_Y = 275;
    localparam integer ZONE_SIZE = 110;
    localparam integer ZONE_BORDER = 4;
    localparam integer PITCH_START_X = 300;
    localparam integer PITCH_START_Y = 200;
    localparam integer BALL_RADIUS = 4;
    localparam integer BALL_FLIGHT_START_X = ZONE_CENTER_X;
    localparam integer BALL_FLIGHT_START_Y = ZONE_CENTER_Y;
    localparam integer BALL_FLIGHT_END_X = 500;
    localparam integer PITCH_DELAY_FRAMES = 180;
    localparam integer PITCH_TRAVEL_FRAMES = 60;
    localparam integer SWING_MISS_FRAMES = 12;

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
    logic [3:0] ball_row_half_width;
    logic [7:0] ball_progress = 8'd0;
    logic [7:0] scene1_frame_count = 8'd0;
    logic [5:0] pitch_progress = 6'd0;
    logic miss_pending;
    logic [3:0] miss_frame_count;
    logic [16:0] ball_x_product;
    logic [15:0] ball_curve_product;
    logic [13:0] pitch_x_product;
    logic [13:0] pitch_y_product;
    logic [8:0] flight_ball_x;
    logic [8:0] flight_ball_y;
    logic [9:0] pitch_ball_x;
    logic [9:0] pitch_ball_y;
    logic in_canvas;
    logic in_ball;
    logic in_hit_image;
    logic zone_border;
    logic ball_hits_bat;
    logic in_object;
    logic background_valid_q;
    logic hit_image_q;
    logic zone_border_q;
    logic in_ball_q;
    logic in_object_q;
    logic bat_hollow_q;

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
        in_hit_image = scene2 && valid &&
                       (canvas_x >= HIT_IMAGE_X) &&
                       (canvas_x < HIT_IMAGE_X + HIT_IMAGE_W) &&
                       (canvas_y >= HIT_IMAGE_Y) &&
                       (canvas_y < HIT_IMAGE_Y + HIT_IMAGE_H);
        hit_image_addr = 15'd0;
        if (in_hit_image)
            hit_image_addr = ((canvas_y - HIT_IMAGE_Y) * HIT_IMAGE_W) +
                             (canvas_x - HIT_IMAGE_X);
        bat_addr = 12'd0;
        if ((canvas_x >= object_x) && (canvas_x < object_x + IMAGE_W) &&
            (canvas_y >= object_y) && (canvas_y < object_y + IMAGE_H))
            bat_addr = ((canvas_y - object_y) * IMAGE_W) +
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
        ball_x_product = {9'd0, ball_progress} *
                         (BALL_FLIGHT_END_X - BALL_FLIGHT_START_X + 1);
        ball_curve_product = {8'd0, ball_progress} *
                             {8'd0, (8'd255 - ball_progress)};
        flight_ball_x = BALL_FLIGHT_START_X + ball_x_product[16:8];
        flight_ball_y = BALL_FLIGHT_START_Y - ball_curve_product[14:7];
        pitch_x_product = {8'd0, pitch_progress} *
                  (ZONE_CENTER_X - PITCH_START_X);
        pitch_y_product = {8'd0, pitch_progress} *
                  (ZONE_CENTER_Y - PITCH_START_Y);
        pitch_ball_x = PITCH_START_X + (pitch_x_product / 7'd60);
        pitch_ball_y = PITCH_START_Y + (pitch_y_product / 7'd60);
        ball_center_x = scene2 ? {1'b0, flight_ball_x} : pitch_ball_x;
        ball_center_y = scene2 ? {1'b0, flight_ball_y} : pitch_ball_y;
        ball_dx = (canvas_x >= ball_center_x) ?
                  canvas_x - ball_center_x : ball_center_x - canvas_x;
        ball_dy = (canvas_y >= ball_center_y) ?
                  canvas_y - ball_center_y : ball_center_y - canvas_y;
        case (ball_dy)
            10'd0: ball_row_half_width = 4'd8;
            10'd1, 10'd2, 10'd3: ball_row_half_width = 4'd7;
            10'd4, 10'd5: ball_row_half_width = 4'd6;
            10'd6: ball_row_half_width = 4'd5;
            10'd7: ball_row_half_width = 4'd3;
            10'd8: ball_row_half_width = 4'd0;
            default: ball_row_half_width = 4'd0;
        endcase
        in_ball = valid && (ball_dx*ball_dx + ball_dy*ball_dy <= BALL_RADIUS*BALL_RADIUS);
        in_object = (canvas_x >= object_x) &&
                    (canvas_x < object_x + IMAGE_W) &&
                    (canvas_y >= object_y) &&
                    (canvas_y < object_y + IMAGE_H);
        ball_hits_bat = (ball_center_x + BALL_RADIUS >= object_x) &&
                        (ball_center_x <= object_x + IMAGE_W + BALL_RADIUS) &&
                        (ball_center_y + BALL_RADIUS >= object_y) &&
                        (ball_center_y <= object_y + IMAGE_H + BALL_RADIUS);

    end

    always_comb begin
        background_color = BAT_UI_PALETTE[background_index * 12 +: 12];
    end

    always_ff @(posedge pclk) begin
        if (reset) begin
            ball_progress <= 8'd0;
            scene1_frame_count <= 8'd0;
            pitch_progress <= 6'd0;
        end else if (scene2) begin
            scene1_frame_count <= 8'd0;
            pitch_progress <= 6'd0;

            if (valid && (h_cnt == CANVAS_W - 1) &&
                (v_cnt == CANVAS_H - 1) && (ball_progress != 8'hFF)) begin
                if (ball_progress >= 8'd254)
                    ball_progress <= 8'hFF;
                else
                    ball_progress <= ball_progress + 8'd2;
            end
        end else begin
            ball_progress <= 8'd0;

            if (miss_pulse) begin
                scene1_frame_count <= 8'd0;
                pitch_progress <= 6'd0;
            end else if (valid && (h_cnt == CANVAS_W - 1) &&
                (v_cnt == CANVAS_H - 1)) begin
                if (scene1_frame_count < PITCH_DELAY_FRAMES)
                    scene1_frame_count <= scene1_frame_count + 1'b1;
                else if (pitch_progress < PITCH_TRAVEL_FRAMES)
                    pitch_progress <= pitch_progress + 1'b1;
            end
        end
    end

    always_ff @(posedge pclk) begin
        if (reset) begin
            hit_pulse <= 1'b0;
            miss_pulse <= 1'b0;
            miss_pending <= 1'b0;
            miss_frame_count <= 4'd0;
        end else begin
            hit_pulse <= 1'b0;
            miss_pulse <= 1'b0;

            if (scene2) begin
                miss_pending <= 1'b0;
                miss_frame_count <= 4'd0;
            end else begin
                if (swing_pulse && !miss_pending) begin
                    if (ball_hits_bat)
                        hit_pulse <= 1'b1;
                    else begin
                        miss_pending <= 1'b1;
                        miss_frame_count <= 4'd0;
                    end
                end

                if (miss_pending && valid &&
                    (h_cnt == CANVAS_W - 1) &&
                    (v_cnt == CANVAS_H - 1)) begin
                    if (miss_frame_count == SWING_MISS_FRAMES - 1) begin
                        miss_pulse <= 1'b1;
                        miss_pending <= 1'b0;
                        miss_frame_count <= 4'd0;
                    end else begin
                        miss_frame_count <= miss_frame_count + 1'b1;
                    end
                end
            end
        end
    end

    // Align dynamic overlays with the synchronous background BRAM pixel.
    always_ff @(posedge pclk) begin
        if (reset) begin
            background_valid_q <= 1'b0;
            hit_image_q <= 1'b0;
            zone_border_q <= 1'b0;
            in_ball_q <= 1'b0;
            in_object_q <= 1'b0;
            bat_hollow_q <= 1'b0;
        end else begin
            background_valid_q <= valid && in_canvas;
            hit_image_q <= in_hit_image;
            zone_border_q <= valid && zone_border;
            in_ball_q <= in_ball;
            in_object_q <= valid && in_object;
            bat_hollow_q <= bat_hollow;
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
    end

endmodule