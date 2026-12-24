module vga_render (
    input  logic        pclk,
    input  logic        reset,
    input  logic        valid,
    input  logic [9:0]  h_cnt,
    input  logic [9:0]  v_cnt,
    input  logic [8:0]  image_x,
    input  logic [7:0]  image_y,
    input  logic        bat_hollow,
    output logic [3:0]  vga_r,
    output logic [3:0]  vga_g,
    output logic [3:0]  vga_b
);

    localparam integer CANVAS_W = 640;
    localparam integer CANVAS_H = 480;
    localparam integer IMAGE_W = 160;
    localparam integer IMAGE_H = 32;
    localparam integer BAT_BORDER = 4;
    localparam integer BATTER_X = 40;
    localparam integer BATTER_Y = 140;
    localparam integer BATTER_IMAGE_W = 200;
    localparam integer BATTER_IMAGE_H = 200;
    localparam integer ZONE_X = 240;
    localparam integer ZONE_Y = 160;
    localparam integer ZONE_SIZE = 160;
    localparam integer ZONE_BORDER = 4;
    localparam integer FIELD_HORIZON_Y = 140;

    logic [9:0] canvas_x;
    logic [8:0] canvas_y;
    logic [9:0] object_x;
    logic [8:0] object_y;
    logic [8:0] field_depth;
    logic [8:0] field_half_width;
    logic [9:0] field_left;
    logic [9:0] field_right;
    logic [9:0] center_distance;
    logic [7:0] batter_local_x;
    logic [7:0] batter_local_y;
    logic [15:0] batter_addr;
    logic [11:0] batter_pixel;
    logic in_canvas;
    logic in_zone;
    logic zone_border;
    logic in_object;
    logic bat_border;
    logic in_field;
    logic foul_line;
    logic in_batter;
    logic in_batter_q;
    logic in_object_q;
    logic bat_border_q;
    logic bat_hollow_q;
    logic [3:0] scene_r;
    logic [3:0] scene_g;
    logic [3:0] scene_b;
    logic [3:0] scene_r_q;
    logic [3:0] scene_g_q;
    logic [3:0] scene_b_q;

    blk_mem_gen_0 batter_image (
        .clka(pclk),
        .wea(1'b0),
        .addra(batter_addr),
        .dina(12'd0),
        .douta(batter_pixel)
    );

    always_comb begin
        // Render on the native 640x480 raster; joystick positions are 320x240.
        canvas_x = h_cnt;
        canvas_y = v_cnt[8:0];
        in_canvas = (canvas_x < CANVAS_W) && (canvas_y < CANVAS_H);
        object_x = {image_x, 1'b0};
        object_y = {image_y, 1'b0};
        center_distance = (canvas_x >= 10'd320) ?
                          canvas_x - 10'd320 : 10'd320 - canvas_x;
        field_depth = (canvas_y >= FIELD_HORIZON_Y) ?
                      canvas_y - FIELD_HORIZON_Y : 9'd0;
        // The field widens toward the viewer and narrows at the horizon.
        field_half_width = 9'd64 + field_depth - (field_depth >> 2);
        field_left = 10'd320 - {1'b0, field_half_width};
        field_right = 10'd320 + {1'b0, field_half_width};
        in_field = (canvas_y >= FIELD_HORIZON_Y) &&
                   (canvas_x >= field_left) && (canvas_x <= field_right);
        foul_line = in_field && (field_half_width > 9'd2) &&
                    (center_distance >= field_half_width - 9'd2);
        in_batter = valid &&
                    (canvas_x >= BATTER_X) &&
                    (canvas_x < BATTER_X + BATTER_IMAGE_W) &&
                    (canvas_y >= BATTER_Y) &&
                    (canvas_y < BATTER_Y + BATTER_IMAGE_H);
        batter_local_x = in_batter ? canvas_x - BATTER_X : 8'd0;
        batter_local_y = in_batter ? canvas_y - BATTER_Y : 8'd0;
        batter_addr = batter_local_y * 16'd200 + batter_local_x;
        in_zone = (canvas_x >= ZONE_X) &&
                  (canvas_x < ZONE_X + ZONE_SIZE) &&
                  (canvas_y >= ZONE_Y) &&
                  (canvas_y < ZONE_Y + ZONE_SIZE);
        zone_border = in_zone &&
                      ((canvas_x < ZONE_X + ZONE_BORDER) ||
                       (canvas_x >= ZONE_X + ZONE_SIZE - ZONE_BORDER) ||
                       (canvas_y < ZONE_Y + ZONE_BORDER) ||
                       (canvas_y >= ZONE_Y + ZONE_SIZE - ZONE_BORDER));

        in_object = (canvas_x >= object_x) &&
                    (canvas_x < object_x + IMAGE_W) &&
                    (canvas_y >= object_y) &&
                    (canvas_y < object_y + IMAGE_H);
        bat_border = in_object &&
                     ((canvas_x < object_x + BAT_BORDER) ||
                      (canvas_x >= object_x + IMAGE_W - BAT_BORDER) ||
                      (canvas_y < object_y + BAT_BORDER) ||
                      (canvas_y >= object_y + IMAGE_H - BAT_BORDER));

        scene_r = 4'h0;
        scene_g = 4'h0;
        scene_b = 4'h0;

        if (valid) begin
            if (in_canvas) begin
                scene_r = 4'h5;
                scene_g = 4'hA;
                scene_b = 4'hF;

                if (canvas_y >= 9'd112 && canvas_y < FIELD_HORIZON_Y) begin
                    scene_r = 4'h7;
                    scene_g = 4'h8;
                    scene_b = 4'hA;
                end else if (in_field) begin
                    scene_r = 4'h1;
                    scene_g = canvas_y[5] ? 4'hA : 4'h8;
                    scene_b = 4'h2;

                    if (foul_line) begin
                        scene_r = 4'hF;
                        scene_g = 4'hF;
                        scene_b = 4'hE;
                    end
                end else if (canvas_y >= FIELD_HORIZON_Y) begin
                    scene_r = 4'h4;
                    scene_g = 4'h7;
                    scene_b = 4'h4;
                end

                if (zone_border) begin
                    scene_r = 4'hF;
                    scene_g = 4'hF;
                    scene_b = 4'hF;
                end
            end
        end
    end

    // Delay scene and overlay state to align with the synchronous BRAM pixel.
    always_ff @(posedge pclk) begin
        if (reset) begin
            scene_r_q <= 4'h0;
            scene_g_q <= 4'h0;
            scene_b_q <= 4'h0;
            in_batter_q <= 1'b0;
            in_object_q <= 1'b0;
            bat_border_q <= 1'b0;
            bat_hollow_q <= 1'b0;
        end else begin
            scene_r_q <= scene_r;
            scene_g_q <= scene_g;
            scene_b_q <= scene_b;
            in_batter_q <= in_batter;
            in_object_q <= valid && in_object;
            bat_border_q <= bat_border;
            bat_hollow_q <= bat_hollow;
        end
    end

    // layer hierarchy
    always_comb begin
        vga_r = scene_r_q;
        vga_g = scene_g_q;
        vga_b = scene_b_q;

        if (in_batter_q) begin
            vga_r = batter_pixel[11:8];
            vga_g = batter_pixel[7:4];
            vga_b = batter_pixel[3:0];
        end

        if (in_object_q) begin
            if (!bat_hollow_q) begin
                vga_r = 4'h9;
                vga_g = 4'h5;
                vga_b = 4'h2;
            end else if (bat_border_q) begin
                vga_r = 4'h8;
                vga_g = 4'h8;
                vga_b = 4'h8;
            end
        end
    end

endmodule