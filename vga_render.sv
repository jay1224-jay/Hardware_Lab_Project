module vga_render (
    input  logic        valid,
    input  logic [9:0]  h_cnt,
    input  logic [9:0]  v_cnt,
    input  logic [8:0]  image_x,
    input  logic [7:0]  image_y,
    output logic [3:0]  vga_r,
    output logic [3:0]  vga_g,
    output logic [3:0]  vga_b
);

    localparam integer CANVAS_W = 320;
    localparam integer CANVAS_H = 240;
    localparam integer IMAGE_W = 24;
    localparam integer IMAGE_H = 24;
    localparam integer ZONE_X = 120;
    localparam integer ZONE_Y = 80;
    localparam integer ZONE_SIZE = 80;
    localparam integer ZONE_BORDER = 2;

    logic [8:0] canvas_x;
    logic [7:0] canvas_y;
    logic [8:0] object_x;
    logic [7:0] object_y;
    logic [4:0] image_px;
    logic [4:0] image_py;
    logic in_canvas;
    logic in_zone;
    logic zone_border;
    logic in_object;

    always_comb begin
        // Scale the 320x240 logical canvas to the 640x480 VGA raster.
        canvas_x = h_cnt[9:1];
        canvas_y = v_cnt[8:1];
        in_canvas = (canvas_x < CANVAS_W) && (canvas_y < CANVAS_H);
        object_x = image_x;
        object_y = image_y;
        image_px = '0;
        image_py = '0;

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

        vga_r = 4'h0;
        vga_g = 4'h0;
        vga_b = 4'h0;

        if (valid) begin
            if (in_canvas) begin
                vga_r = 4'h0;
                vga_g = 4'h5;
                vga_b = 4'h1;

                if (zone_border) begin
                    vga_r = 4'hF;
                    vga_g = 4'hF;
                    vga_b = 4'hF;
                end

                if (in_object) begin
                    image_px = canvas_x - object_x;
                    image_py = canvas_y - object_y;

                    // Temporary movable image placeholder; replace with image data.
                    if (image_px[1] == image_py[1]) begin
                        vga_r = 4'hF;
                        vga_g = 4'hF;
                        vga_b = 4'hF;
                    end else begin
                        vga_r = 4'hF;
                        vga_g = 4'h2;
                        vga_b = 4'h2;
                    end
                end
            end
        end
    end

endmodule