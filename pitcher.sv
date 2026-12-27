module pitcher_test (
    input  logic        clk,
    input  logic        rst,
    input  logic        tick_60hz,

    input  logic        up,
    input  logic        down,
    input  logic        left,
    input  logic        right,
    input  logic        enter,
<<<<<<< HEAD

    input  logic        pitch_done,

    output logic [1:0]  pitch_type,
=======
    //handshake.sv
    input  logic        tx_busy, 
    output logic        tx_start,
    output logic [11:0] tx_data,
    
    input  logic        rx_start,
    input  logic [11:0] rx_data,
    //vga.sv / trajectory_pitcher.sv
    output logic [2:0]  UI_state,     //VGA根據投手狀態切換畫面
    output logic [1:0]  pitch_type,   //0: 直球、1: 曲球、2: 指叉球、3: 伸卡球
>>>>>>> 16d5ff891b5e9d03b82b09ab572cf96b7ac6811f
    output logic [4:0]  aim_x,
    output logic [4:0]  aim_y,
    output logic        pitch_start,
    output logic [15:0] LED
);
    localparam logic [2:0] STATE_TYPE = 3'd0;
    localparam logic [2:0] STATE_AIM  = 3'd1;
    localparam logic [2:0] STATE_SEND = 3'd2;
    localparam logic [2:0] STATE_WAIT = 3'd3;

    localparam logic [1:0] PITCH_4SEAM  = 2'd0;
    localparam logic [1:0] PITCH_CURVE  = 2'd1;
    localparam logic [1:0] PITCH_SPLIT  = 2'd2;
    localparam logic [1:0] PITCH_SINKER = 2'd3;

    logic [2:0] state;
    logic       done_seen;
    logic [2:0] aim_div;

    always_ff @(posedge clk) begin
        if (rst) begin
            LED         <= 16'd0;
            state       <= STATE_TYPE;
            pitch_type  <= PITCH_4SEAM;
            aim_x       <= 5'd16;
            aim_y       <= 5'd16;
            pitch_start <= 1'b0;
            done_seen   <= 1'b0;
            aim_div     <= 3'd0;
        end else begin
            pitch_start <= 1'b0;

            case (state)
                STATE_TYPE: begin
                    LED[3:0]  <= 4'b0001;
                    done_seen <= 1'b0;
                    aim_div   <= 3'd0;

                    if (up) begin
                        pitch_type <= PITCH_4SEAM;
                        LED[15:12] <= 4'b0001;
                        aim_x      <= 5'd16;
                        aim_y      <= 5'd16;
                        state      <= STATE_AIM;
                    end else if (left) begin
                        pitch_type <= PITCH_CURVE;
                        LED[15:12] <= 4'b0010;
                        aim_x      <= 5'd16;
                        aim_y      <= 5'd16;
                        state      <= STATE_AIM;
                    end else if (down) begin
                        pitch_type <= PITCH_SPLIT;
                        LED[15:12] <= 4'b0100;
                        aim_x      <= 5'd16;
                        aim_y      <= 5'd16;
                        state      <= STATE_AIM;
                    end else if (right) begin
                        pitch_type <= PITCH_SINKER;
                        LED[15:12] <= 4'b1000;
                        aim_x      <= 5'd16;
                        aim_y      <= 5'd16;
                        state      <= STATE_AIM;
                    end
                end

                STATE_AIM: begin
                    LED[3:0] <= 4'b0010;

                    if (tick_60hz) begin
                        if (aim_div == 3'd5) begin
                            aim_div <= 3'd0;
                            if (up    && aim_y > 5'd0)  aim_y <= aim_y - 5'd1;
                            if (down  && aim_y < 5'd31) aim_y <= aim_y + 5'd1;
                            if (left  && aim_x > 5'd0)  aim_x <= aim_x - 5'd1;
                            if (right && aim_x < 5'd31) aim_x <= aim_x + 5'd1;
                        end else begin
                            aim_div <= aim_div + 3'd1;
                        end
                    end

                    if (enter) begin
                        state <= STATE_SEND;
                    end
                end

                STATE_SEND: begin
                    LED[3:0]    <= 4'b0100;
                    pitch_start <= 1'b1;
                    done_seen   <= 1'b0;
                    state       <= STATE_WAIT;
                end

                STATE_WAIT: begin
                    LED[3:0] <= 4'b1000;
                    if (pitch_done) begin
                        done_seen <= 1'b1;
                    end
                    if (done_seen || pitch_done) begin
                        done_seen <= 1'b0;
                        state     <= STATE_TYPE;
                    end
                end

                default: state <= STATE_TYPE;
            endcase
        end
    end
    
endmodule