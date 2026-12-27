`timescale 1ns / 1ps

module pitcher_top (
    input  logic       clk,        // 100MHz (W5)
    input  logic       rst,        // Reset (sw[15] R2)

    // Pmod JSTK 搖桿 SPI 腳位
    input  logic       JSTK_MISO,
    output logic       JSTK_MOSI,
    output logic       JSTK_SCLK,
    output logic       JSTK_CS,

    // VGA 輸出
    output logic       hsync,
    output logic       vsync,
    output logic [3:0] vgaRed,
    output logic [3:0] vgaGreen,
    output logic [3:0] vgaBlue,
    output logic [3:0] LED
);

    // ==========================================
    // 1. 產生 25MHz pclk 與 60Hz tick
    // ==========================================
    logic [1:0] clk_div;
    logic       pclk;
    always_ff @(posedge clk) begin
        if (rst) clk_div <= 2'd0;
        else     clk_div <= clk_div + 2'd1;
    end
    assign pclk = clk_div[1]; // 100MHz / 4 = 25MHz

    logic [20:0] tick_cnt;
    logic        tick_60hz;
    always_ff @(posedge clk) begin
        if (rst) begin
            tick_cnt  <= 21'd0;
            tick_60hz <= 1'b0;
        end else if (tick_cnt == 21'd1_666_666) begin
            tick_cnt  <= 21'd0;
            tick_60hz <= 1'b1;
        end else begin
            tick_cnt  <= tick_cnt + 21'd1;
            tick_60hz <= 1'b0;
        end
    end

    // ==========================================
    // 2. 搖桿模組 (joystick.sv)
    // ==========================================
    logic [8:0] jstk_x;
    logic [7:0] jstk_y;
    logic [9:0] jstk_x_axis;
    logic [7:0] jstk_y_axis;
    logic [7:0] jstk_btn;

    joystick u_joystick (
        .clk        (clk),
        .reset      (rst),
        .miso       (JSTK_MISO),
        .mosi       (JSTK_MOSI),
        .sclk       (JSTK_SCLK),
        .cs         (JSTK_CS),
        .x_position (jstk_x),
        .y_position (jstk_y),
        .x_axis     (jstk_x_axis),
        .y_axis     (jstk_y_axis),
        .buttons    (jstk_btn)
    );

    // The pitcher uses live stick axes, not the batter's integrated cursor.
    // JSTK center is approximately X=512, Y=128; hysteresis-sized dead zones
    // prevent small ADC noise from generating repeated aim steps.
    logic up, down, left, right, enter;
    assign up    = (jstk_y_axis < 8'd116);
    assign down  = (jstk_y_axis > 8'd140);
    assign left  = (jstk_x_axis > 10'd552);
    assign right = (jstk_x_axis < 10'd472);

    // Debounce and edge-detect the JSTK trigger button like the batter controls.
    logic btn_meta, btn_sync, btn_debounced, btn_prev;
    logic [19:0] btn_count;
    localparam integer BTN_DEBOUNCE_CYCLES = 1000000;
    always_ff @(posedge clk) begin
        if (rst) begin
            btn_meta      <= 1'b0;
            btn_sync      <= 1'b0;
            btn_debounced <= 1'b0;
            btn_prev      <= 1'b0;
            btn_count     <= 20'd0;
        end else begin
            btn_meta <= jstk_btn[0];
            btn_sync <= btn_meta;
            btn_prev <= btn_debounced;

            if (btn_sync == btn_debounced) begin
                btn_count <= 20'd0;
            end else if (btn_count == BTN_DEBOUNCE_CYCLES - 1) begin
                btn_debounced <= btn_sync;
                btn_count <= 20'd0;
            end else begin
                btn_count <= btn_count + 20'd1;
            end
        end
    end
    assign enter = btn_debounced && !btn_prev;

    // ==========================================
    // 3. 投手邏輯 (pitcher.sv)
    // ==========================================
    logic        tx_start;
    logic        tx_busy;
    logic [11:0] tx_data;
    logic        rx_start;
    logic [11:0] rx_data;
    logic [2:0]  UI_state;
    logic [1:0]  pitch_type;
    logic [4:0]  aim_x, aim_y;
    logic [3:0]  circle_val;
    logic [2:0]  accuracy_val;
    logic [1:0]  balls, strikes, outs;
    logic [2:0]  bases;
    logic [3:0]  score;
    logic [2:0]  result, zone;
    logic        half_inning_end;

    // Local stand-in for the PMOD transmitter during single-board testing.
    logic [2:0] tx_mock_count;
    always_ff @(posedge clk) begin
        if (rst) begin
            tx_busy       <= 1'b0;
            tx_mock_count <= 3'd0;
        end else if (!tx_busy && tx_start) begin
            tx_busy       <= 1'b1;
            tx_mock_count <= 3'd4;
        end else if (tx_busy) begin
            if (tx_mock_count == 3'd1) begin
                tx_busy       <= 1'b0;
                tx_mock_count <= 3'd0;
            end else begin
                tx_mock_count <= tx_mock_count - 3'd1;
            end
        end
    end

    pitcher u_pitcher (
        .clk             (clk),
        .rst             (rst),
        .tick_60hz       (tick_60hz),
        .enable          (1'b1),
        .up              (up),
        .down            (down),
        .left            (left),
        .right           (right),
        .enter           (enter),
        .tx_busy         (tx_busy),
        .tx_start        (tx_start),
        .tx_data         (tx_data),
        .rx_start        (rx_start),
        .rx_data         (rx_data),
        .UI_state        (UI_state),
        .pitch_type      (pitch_type),
        .aim_x           (aim_x),
        .aim_y           (aim_y),
        .circle_val      (circle_val),
        .accuracy_val    (accuracy_val),
        .balls           (balls),
        .strikes         (strikes),
        .outs            (outs),
        .bases           (bases),
        .score           (score),
        .result          (result),
        .zone            (zone),
        .half_inning_end (half_inning_end)
    );

    // ==========================================
    // 4. 投球軌跡運算 (trajectory.sv)
    // ==========================================
    // 當 pitcher 進入 STATE_WAIT (3'd4) 時發出 1-cycle pitch_start 脈衝
    logic [2:0] prev_state;
    always_ff @(posedge clk) begin
        if (rst) prev_state <= 3'd0;
        else     prev_state <= UI_state;
    end
    logic pitch_start;
    assign pitch_start = (UI_state == 3'd4) && (prev_state != 3'd4);

    // 投球飛行狀態
    logic pitch_active, pitch_done, fly_done;
    always_ff @(posedge clk) begin
        if (rst || pitch_done) pitch_active <= 1'b0;
        else if (pitch_start)  pitch_active <= 1'b1;
    end

    logic signed [10:0] ball_x, ball_y;
    logic        [5:0]  ball_r, pitch_t;

    trajectory u_trajectory (
        .clk          (clk),
        .rst          (rst),
        .tick_60hz    (tick_60hz),
        .is_pitcher   (1'b1),        // 投手視角：球由大變小
        .pitch_active (pitch_active),
        .pitch_start  (pitch_start),
        .hit_active   (1'b0),        // 單板測試先測投球
        .hit_start    (1'b0),
        .pitch_type   (pitch_type),
        .aim_x        (aim_x),
        .aim_y        (aim_y),
        .zone         (zone),
        .ball_x       (ball_x),
        .ball_y       (ball_y),
        .ball_r       (ball_r),
        .pitch_t      (pitch_t),
        .pitch_done   (pitch_done),
        .fly_done     (fly_done)
    );

    // 單板測試：球到本壘板 (pitch_done) 就模擬回傳好球 (RESULT_STRIKE=1)
    assign rx_start = pitch_done;
    assign rx_data  = {6'd0, 3'd1, 3'd4};

    // ==========================================
    // 5. VGA 時序控制 (vga_controller.sv)
    // ==========================================
    logic       valid;
    logic [9:0] h_cnt, v_cnt;
    logic       vsync_d;
    logic [2:0] frame_UI_state;
    logic [1:0] frame_pitch_type;
    logic [4:0] frame_aim_x, frame_aim_y;
    logic [3:0] frame_circle_val;
    logic [2:0] frame_accuracy_val;
    logic       frame_pitch_active;
    logic signed [10:0] frame_ball_x, frame_ball_y;
    logic [5:0] frame_ball_r;
    logic [1:0] frame_balls, frame_strikes, frame_outs;
    logic [2:0] frame_bases;
    logic [3:0] frame_score;
    logic [2:0] frame_result;

    // Keep all render inputs stable for each active VGA frame.
    always_ff @(posedge pclk) begin
        if (rst) begin
            vsync_d            <= 1'b1;
            frame_UI_state     <= 3'd0;
            frame_pitch_type   <= 2'd0;
            frame_aim_x        <= 5'd16;
            frame_aim_y        <= 5'd16;
            frame_circle_val   <= 4'd15;
            frame_accuracy_val <= 3'd7;
            frame_pitch_active <= 1'b0;
            frame_ball_x       <= 11'sd320;
            frame_ball_y       <= 11'sd180;
            frame_ball_r       <= 6'd16;
            frame_balls        <= 2'd0;
            frame_strikes      <= 2'd0;
            frame_outs         <= 2'd0;
            frame_bases         <= 3'd0;
            frame_score         <= 4'd0;
            frame_result        <= 3'd0;
        end else begin
            vsync_d <= vsync;
            if (vsync && !vsync_d) begin
                frame_UI_state     <= UI_state;
                frame_pitch_type   <= pitch_type;
                frame_aim_x        <= aim_x;
                frame_aim_y        <= aim_y;
                frame_circle_val   <= circle_val;
                frame_accuracy_val <= accuracy_val;
                frame_pitch_active <= pitch_active;
                frame_ball_x       <= ball_x;
                frame_ball_y       <= ball_y;
                frame_ball_r       <= ball_r;
                frame_balls        <= balls;
                frame_strikes      <= strikes;
                frame_outs         <= outs;
                frame_bases         <= bases;
                frame_score         <= score;
                frame_result        <= result;
            end
        end
    end

    vga_controller u_vga_controller (
        .pclk  (pclk),
        .reset (rst),
        .hsync (hsync),
        .vsync (vsync),
        .valid (valid),
        .h_cnt (h_cnt),
        .v_cnt (v_cnt)
    );

    // ==========================================
    // 6. VGA 畫面渲染 (pitcher_render.sv)
    // ==========================================
    vga_render_pitch u_vga_render (
        .pclk        (pclk),
        .reset       (rst),
        .valid       (valid),
        .h_cnt       (h_cnt),
        .v_cnt       (v_cnt),
        .UI_state    (frame_UI_state),
        .pitch_type  (frame_pitch_type),
        .aim_x       (frame_aim_x),
        .aim_y       (frame_aim_y),
        .circle_val  (frame_circle_val),
        .accuracy_val(frame_accuracy_val),
        .ball_active (frame_pitch_active),
        .ball_x      (frame_ball_x),
        .ball_y      (frame_ball_y),
        .ball_r      (frame_ball_r),
        .balls       (frame_balls),
        .strikes     (frame_strikes),
        .outs         (frame_outs),
        .bases        (frame_bases),
        .score        (frame_score),
        .result       (frame_result),
        .vga_r       (vgaRed),
        .vga_g       (vgaGreen),
        .vga_b       (vgaBlue)
    );

    always_comb begin
        LED[0] = up;
        LED[1] = left;
        LED[2] = right;
        LED[3] = down;
    end

endmodule