module vga_render (
    input  logic        pclk,
    input  logic        reset,
    input  logic        valid,
    input  logic [9:0]  h_cnt,
    input  logic [9:0]  v_cnt,
    input  logic [8:0]  image_x,
    input  logic [7:0]  image_y,
    input  logic        image_blue,
    output logic [3:0]  vga_r,
    output logic [3:0]  vga_g,
    output logic [3:0]  vga_b
);

    localparam integer CANVAS_W = 640;
    localparam integer CANVAS_H = 480;
    localparam integer IMAGE_W = 48;
    localparam integer IMAGE_H = 48;
    localparam integer ZONE_X = 240;
    localparam integer ZONE_Y = 160;
    localparam integer ZONE_SIZE = 160;
    localparam integer ZONE_BORDER = 4;

    logic [9:0] canvas_x;
    logic [8:0] canvas_y;
    logic [9:0] object_x;
    logic [8:0] object_y;
    logic in_canvas;
    logic in_zone;
    logic zone_border;
    logic in_object;
    logic [3:0] pixel_r;
    logic [3:0] pixel_g;
    logic [3:0] pixel_b;

    always_comb begin
        // Render on the native 640x480 raster; joystick positions are 320x240.
        canvas_x = h_cnt;
        canvas_y = v_cnt[8:0];
        in_canvas = (canvas_x < CANVAS_W) && (canvas_y < CANVAS_H);
        object_x = {image_x, 1'b0};
        object_y = {image_y, 1'b0};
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

        pixel_r = 4'h0;
        pixel_g = 4'h0;
        pixel_b = 4'h0;

        if (valid) begin
            if (in_canvas) begin
                pixel_r = 4'h0;
                pixel_g = 4'h5;
                pixel_b = 4'h1;

                if (zone_border) begin
                    pixel_r = 4'hF;
                    pixel_g = 4'hF;
                    pixel_b = 4'hF;
                end

                if (in_object) begin
                    pixel_r = image_blue ? 4'h0 : 4'hF;
                    pixel_g = 4'h2;
                    pixel_b = image_blue ? 4'hF : 4'h2;
                end
            end
        end
    end

    // Register RGB to align with the controller's registered sync signals.
    always_ff @(posedge pclk) begin
        if (reset) begin
            vga_r <= 4'h0;
            vga_g <= 4'h0;
            vga_b <= 4'h0;
        end else begin
            vga_r <= pixel_r;
            vga_g <= pixel_g;
            vga_b <= pixel_b;
        end
    end

endmodule