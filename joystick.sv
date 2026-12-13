module joystick (
    input  logic clk,
    input  logic reset,
    input  logic miso,
    output logic mosi,
    output logic sclk,
    output logic cs,
    output logic [8:0] x_position,
    output logic [7:0] y_position,
    output logic [7:0] buttons
);

    // Pmod JSTK (legacy) uses SPI mode-like transfers.  The module
    // continuously sends five bytes and receives five bytes from the Pmod.
    localparam integer CLK_DIV = 500; // 100 MHz / 500 = 200 kHz
    localparam integer IDLE_TICKS = 10000;

    logic [8:0] tick_count;
    logic [13:0] idle_count;
    logic busy;
    logic [5:0] bit_count;
    logic [2:0] byte_count;
    logic [7:0] shift_reg;
    logic [7:0] rx_byte [0:3];
    logic frame_ready;

    logic [15:0] x_raw;
    logic [15:0] y_raw;
    logic [8:0] x_scaled;
    logic [7:0] y_scaled;
    logic [7:0] y_filtered;
    logic signed [9:0] x_delta;
    logic signed [9:0] y_delta;
    logic signed [9:0] x_next;
    logic signed [9:0] y_next;

    always_ff @(posedge clk) begin
        if (reset) begin
            cs          <= 1'b1;
            sclk        <= 1'b0;
            mosi        <= 1'b0;
            tick_count  <= 0;
            idle_count  <= 0;
            busy        <= 1'b0;
            bit_count   <= 0;
            byte_count  <= 0;
            shift_reg   <= 0;
            frame_ready <= 1'b0;
            x_raw       <= 16'd32768;
            y_raw       <= 16'd32768;
            buttons     <= 0;
        end else begin
            frame_ready <= 1'b0;

            if (!busy) begin
                cs <= 1'b1;
                sclk <= 1'b0;
                tick_count <= 0;

                if (idle_count < IDLE_TICKS)
                    idle_count <= idle_count + 1;
                else begin
                    idle_count <= 0;
                    busy <= 1'b1;
                    cs <= 1'b0;
                    bit_count <= 0;
                    byte_count <= 0;
                    shift_reg <= 0;
                end
            end else begin
                if (tick_count < CLK_DIV - 1)
                    tick_count <= tick_count + 1;
                else begin
                    tick_count <= 0;

                    if (sclk == 1'b0) begin
                        // Rising edge: sample MISO and shift the receive byte.
                        sclk <= 1'b1;
                        shift_reg <= {shift_reg[6:0], miso};
                        mosi <= 1'b0;
                    end else begin
                        // Falling edge completes one SPI bit.
                        sclk <= 1'b0;

                        if (bit_count == 7) begin
                            bit_count <= 0;

                            if (byte_count == 4) begin
                                busy <= 1'b0;
                                cs <= 1'b1;
                                sclk <= 1'b0;
                                frame_ready <= 1'b1;

                                x_raw <= {rx_byte[0], rx_byte[1]};
                                y_raw <= {rx_byte[2], rx_byte[3]};
                                buttons <= shift_reg;
                            end else begin
                                rx_byte[byte_count] <= shift_reg;
                                byte_count <= byte_count + 1;
                            end
                        end else begin
                            bit_count <= bit_count + 1;
                        end
                    end
                end
            end
        end
    end

    always_comb begin
        // Use half of each axis range to make the object less sensitive.
        // The joystick midpoint (128) still maps to the canvas midpoint.
        // The stick's right direction decreases raw X on this board.
        x_scaled = 9'd240 - ((x_raw[15:8] * 16'd160) >> 8);
        y_scaled = 8'd60 + ((y_filtered * 16'd120) >> 8);
        x_delta = $signed({1'b0, x_scaled[8:0]}) -
                  $signed({1'b0, x_position});
        y_delta = $signed({1'b0, y_scaled[7:0]}) -
                  $signed({2'b00, y_position});
        x_next = $signed({1'b0, x_position}) + (x_delta / 4);
        y_next = $signed({2'b00, y_position}) + (y_delta / 4);
    end

    // Smooth noisy vertical samples before they can move the rendered object.
    always_ff @(posedge clk) begin
        if (reset) begin
            y_filtered <= 8'd128;
        end else if (frame_ready) begin
            y_filtered <= (12'd15 * y_filtered + y_raw[15:8]) >> 4;
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            x_position <= 9'd160;
            y_position <= 8'd120;
        end else if (frame_ready) begin
            if ((x_delta < -10'sd3) || (x_delta > 10'sd3))
                x_position <= x_next[8:0];

            if ((y_delta < -10'sd3) || (y_delta > 10'sd3))
                y_position <= y_next[7:0];
        end
    end

endmodule