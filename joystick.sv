module joystick #(
    parameter integer ZONE_CENTER_X = 320,
    parameter integer ZONE_CENTER_Y = 360,
    parameter integer ZONE_SIZE = 160
) (
    input  logic       clk,       // 100 MHz
    input  logic       reset,     // synchronous, active high
    input  logic       miso,
    output logic       mosi,
    output logic       sclk,
    output logic       cs,
    output logic [8:0] x_position,
    output logic [7:0] y_position,
    output logic [9:0] x_axis,
    output logic [7:0] y_axis,
    output logic [7:0] buttons
);

    // Legacy Pmod JSTK, SPI mode 0, five bytes per frame:
    // X low, X high, Y low, Y high, buttons
    localparam integer CLK_DIV    = 500;    // half period: 100 kHz SCLK
    localparam integer IDLE_TICKS = 10000;  // 100 us between frames
    localparam integer CS_DELAY   = 1500;   // 15 us after CS falls
    localparam integer BYTE_DELAY = 1000;   // 10 us between bytes

    logic [8:0]  tick_count;
    logic [13:0] idle_count;
    logic [10:0] wait_count;
    logic        busy;
    logic [2:0]  bit_count;
    logic [2:0]  byte_count;
    logic [7:0]  shift_reg;
    logic [7:0]  rx_byte [0:3];
    logic        frame_ready;

    logic [9:0]  x_raw, y_raw;
    logic [11:0] y_acc;                     // 8.4 fixed point
    logic [7:0]  y_filtered;
    logic signed [10:0] x_stick_delta, y_stick_delta;
    logic signed [17:0] x_stick_step, y_stick_step;
    logic signed [17:0] x_motion_acc, y_motion_acc;
    logic signed [17:0] x_motion_sum, y_motion_sum;

    localparam logic signed [10:0] DEADZONE = 11'sd20;
    localparam logic signed [17:0] MOTION_THRESHOLD = 18'sd8192;
    // The joystick position is the bat's top-left corner in half-scale units.
    localparam integer BAT_WIDTH = 160;
    localparam integer BAT_HEIGHT = 32;
    localparam logic [8:0] X_MIN =
        (ZONE_CENTER_X - ZONE_SIZE / 2 - BAT_WIDTH / 2 + 1) / 2;
    localparam logic [8:0] X_MAX =
        (ZONE_CENTER_X + ZONE_SIZE / 2 - BAT_WIDTH / 2) / 2;
    localparam logic [7:0] Y_MIN =
        (ZONE_CENTER_Y - ZONE_SIZE / 2 - BAT_HEIGHT / 2 + 1) / 2;
    localparam logic [7:0] Y_MAX =
        (ZONE_CENTER_Y + ZONE_SIZE / 2 - BAT_HEIGHT / 2) / 2;

    always_ff @(posedge clk) begin
        if (reset) begin
            cs          <= 1'b1;
            sclk        <= 1'b0;
            tick_count  <= '0;
            idle_count  <= '0;
            wait_count  <= '0;
            busy        <= 1'b0;
            bit_count   <= '0;
            byte_count  <= '0;
            shift_reg   <= '0;
            frame_ready <= 1'b0;
            x_raw       <= 10'd512;
            y_raw       <= 10'd512;
            buttons     <= '0;
        end else begin
            frame_ready <= 1'b0;

            if (!busy) begin
                cs         <= 1'b1;
                sclk       <= 1'b0;
                tick_count <= '0;

                if (idle_count < IDLE_TICKS)
                    idle_count <= idle_count + 1'b1;
                else begin
                    idle_count <= '0;
                    busy       <= 1'b1;
                    cs         <= 1'b0;
                    wait_count <= CS_DELAY;
                    bit_count  <= '0;
                    byte_count <= '0;
                    shift_reg  <= '0;
                end
            end else if (wait_count != 0) begin
                wait_count <= wait_count - 1'b1;
            end else if (tick_count < CLK_DIV - 1) begin
                tick_count <= tick_count + 1'b1;
            end else begin
                tick_count <= '0;

                if (!sclk) begin
                    // Rising edge: sample MISO
                    sclk      <= 1'b1;
                    shift_reg <= {shift_reg[6:0], miso};
                end else begin
                    // Falling edge completes one bit
                    sclk <= 1'b0;

                    if (bit_count != 3'd7) begin
                        bit_count <= bit_count + 1'b1;
                    end else begin
                        bit_count <= '0;

                        if (byte_count == 3'd4) begin
                            busy        <= 1'b0;
                            cs          <= 1'b1;
                            frame_ready <= 1'b1;
                            x_raw       <= {rx_byte[1][1:0], rx_byte[0]};
                            y_raw       <= {rx_byte[3][1:0], rx_byte[2]};
                            buttons     <= shift_reg;
                        end else begin
                            rx_byte[byte_count[1:0]] <= shift_reg;
                            byte_count <= byte_count + 1'b1;
                            wait_count <= BYTE_DELAY;
                        end
                    end
                end
            end
        end
    end

    assign mosi       = 1'b0;   // LEDs are not controlled
    assign y_filtered = y_acc[11:4];
    assign x_axis     = x_raw;
    assign y_axis     = y_filtered;

    // Smooth vertical noise
    always_ff @(posedge clk) begin
        if (reset)
            y_acc <= 12'd2048;
        else if (frame_ready)
            y_acc <= y_acc - (y_acc >> 4) + y_raw[9:2];
    end

    always_comb begin
        // Convert stick displacement from center into persistent movement.
        x_stick_delta = 11'sd512 - $signed({1'b0, x_raw});
        y_stick_delta = ($signed({3'b000, y_filtered}) - 11'sd128) <<< 2;
        x_stick_step = x_stick_delta;
        y_stick_step = y_stick_delta;
        x_motion_sum = x_motion_acc + x_stick_step;
        y_motion_sum = y_motion_acc + y_stick_step;
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            x_position <= 9'd120;
            y_position <= Y_MIN + ((Y_MAX - Y_MIN) / 2);
            x_motion_acc <= '0;
            y_motion_acc <= '0;
        end else if (frame_ready) begin
            if (x_stick_delta >= -DEADZONE && x_stick_delta <= DEADZONE) begin
                x_motion_acc <= '0;
            end else if ((x_position >= X_MAX && x_stick_delta > DEADZONE) ||
                         (x_position <= X_MIN && x_stick_delta < -DEADZONE)) begin
                x_motion_acc <= '0;
            end else if (x_motion_sum >= MOTION_THRESHOLD) begin
                if (x_position < X_MAX) begin
                    x_position <= x_position + 1'b1;
                    x_motion_acc <= x_motion_sum - MOTION_THRESHOLD;
                end else begin
                    x_motion_acc <= '0;
                end
            end else if (x_motion_sum <= -MOTION_THRESHOLD) begin
                if (x_position > X_MIN) begin
                    x_position <= x_position - 1'b1;
                    x_motion_acc <= x_motion_sum + MOTION_THRESHOLD;
                end else begin
                    x_motion_acc <= '0;
                end
            end else begin
                x_motion_acc <= x_motion_sum;
            end

            if (y_stick_delta >= -DEADZONE && y_stick_delta <= DEADZONE) begin
                y_motion_acc <= '0;
            end else if ((y_position >= Y_MAX && y_stick_delta > DEADZONE) ||
                         (y_position <= Y_MIN && y_stick_delta < -DEADZONE)) begin
                y_motion_acc <= '0;
            end else if (y_motion_sum >= MOTION_THRESHOLD) begin
                if (y_position < Y_MAX) begin
                    y_position <= y_position + 1'b1;
                    y_motion_acc <= y_motion_sum - MOTION_THRESHOLD;
                end else begin
                    y_motion_acc <= '0;
                end
            end else if (y_motion_sum <= -MOTION_THRESHOLD) begin
                if (y_position > Y_MIN) begin
                    y_position <= y_position - 1'b1;
                    y_motion_acc <= y_motion_sum + MOTION_THRESHOLD;
                end else begin
                    y_motion_acc <= '0;
                end
            end else begin
                y_motion_acc <= y_motion_sum;
            end
        end
    end
    
endmodule