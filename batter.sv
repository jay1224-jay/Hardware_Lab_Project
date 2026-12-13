module batter (
    input  logic       clk,
    input  logic       rst,
    input  logic       JSTK_MISO,
    output logic       JSTK_MOSI,
    output logic       JSTK_SCLK,
    output logic       JSTK_CS,
    output logic       hsync,
    output logic       vsync,
    output logic [3:0] vgaRed,
    output logic [3:0] vgaGreen,
    output logic [3:0] vgaBlue,
    output logic [3:0] LED
);

    logic pclk;
    logic [9:0] h_cnt;
    logic [9:0] v_cnt;
    logic       valid;
    logic [8:0] image_x;
    logic [7:0] image_y;
    logic [8:0] image_x_meta;
    logic [7:0] image_y_meta;
    logic [8:0] image_x_sync;
    logic [7:0] image_y_sync;
    logic [8:0] frame_x;
    logic [7:0] frame_y;
    logic       vsync_d;
    logic [7:0] buttons;

    // Basys3 clock = 100 MHz. n=2 makes clk_div toggle at 25 MHz.
    clock_divider #(.n(2)) pixel_clock (
        .clk(clk),
        .clk_div(pclk)
    );

    vga_controller controller (
        .pclk(pclk),
        .reset(rst),
        .hsync(hsync),
        .vsync(vsync),
        .valid(valid),
        .h_cnt(h_cnt),
        .v_cnt(v_cnt)
    );

    always_ff @(posedge pclk) begin
        if (rst) begin
            image_x_meta <= 9'd160;
            image_y_meta <= 8'd120;
            image_x_sync <= 9'd160;
            image_y_sync <= 8'd120;
            frame_x      <= 9'd160;
            frame_y      <= 8'd120;
            vsync_d      <= 1'b1;
        end else begin
            image_x_meta <= image_x;
            image_y_meta <= image_y;
            image_x_sync <= image_x_meta;
            image_y_sync <= image_y_meta;
            vsync_d      <= vsync;

            // Sample the position during vertical blank for the next frame.
            if (vsync && !vsync_d) begin
                frame_x <= image_x_sync;
                frame_y <= image_y_sync;
            end
        end
    end

    joystick joystick_inst (
        .clk(clk),
        .reset(rst),
        .miso(JSTK_MISO),
        .mosi(JSTK_MOSI),
        .sclk(JSTK_SCLK),
        .cs(JSTK_CS),
        .x_position(image_x),
        .y_position(image_y),
        .buttons(buttons)
    );

    vga_render renderer (
        .pclk(pclk),
        .reset(rst),
        .valid(valid),
        .h_cnt(h_cnt),
        .v_cnt(v_cnt),
        .image_x(frame_x),
        .image_y(frame_y),
        .vga_r(vgaRed),
        .vga_g(vgaGreen),
        .vga_b(vgaBlue)
    );

    // Bits are up, left, right, down; diagonals light both relevant LEDs.
    always_comb begin
        LED[0] = image_y_sync < 8'd112;
        LED[1] = image_x_sync < 9'd152;
        LED[2] = image_x_sync > 9'd168;
        LED[3] = image_y_sync > 8'd128;
    end

endmodule