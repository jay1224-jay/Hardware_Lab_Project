module top_pitch_vga (
    input  logic        clk,        // 100MHz (W5)
    input  logic        rst,        

    input  logic        JSTK_MISO,
    output logic        JSTK_MOSI,
    output logic        JSTK_SCLK,
    output logic        JSTK_CS,

    output logic [15:0] LED,

    output logic        hsync,
    output logic        vsync,
    output logic [3:0]  vga_r,
    output logic [3:0]  vga_g,
    output logic [3:0]  vga_b,

    output logic       pmod_valid_out,
    output logic [7:0] pmod_data_out,
    input  logic       pmod_ack_in,
    // 如果打者之後要回傳結果，再保留以下接收腳
    input  logic       pmod_valid_in,
    input  logic [7:0] pmod_data_in,
    output logic       pmod_ack_out
);
    // 1. 除頻 100MHz -> 25MHz
    logic [1:0] div_cnt = 2'd0;
    logic       clk_25m;
    always_ff @(posedge clk) begin
        div_cnt <= div_cnt + 2'd1;
    end
    assign clk_25m = div_cnt[1];

    // 2. 搖桿模組 (100MHz 域)
    logic [8:0] jstk_x;
    logic [7:0] jstk_y;
    logic [9:0] jstk_x_axis;
    logic [7:0] jstk_y_axis;
    logic [7:0] jstk_btn;

    logic       hs_tx_start, hs_tx_busy;
    logic [7:0] hs_tx_data;
    logic       hs_rx_start;
    logic [7:0] hs_rx_data;

    handshake #(.WIDTH(8)) u_handshake (
        .clk           (clk_25m),      // 建議用同一個 clock 域 (25MHz)
        .rst           (rst),
        .tx_start      (hs_tx_start),
        .tx_data       (hs_tx_data),
        .tx_busy       (hs_tx_busy),
        .pmod_valid    (pmod_valid_out),
        .pmod_rx_data  (pmod_data_out),
        .pmod_ack_in   (pmod_ack_in),
        .rx_start      (hs_rx_start),
        .rx_data       (hs_rx_data),
        .pmod_valid_in (pmod_valid_in),
        .pmod_tx_data  (pmod_data_in),
        .pmod_ack_out  (pmod_ack_out)
    );

    // 雙封包發送狀態機
    typedef enum logic [1:0] {
        PKT_IDLE,
        PKT_SEND_0,
        PKT_WAIT_0,
        PKT_SEND_1
    } pkt_state_t;

    pkt_state_t pkt_state;
    logic [1:0] latch_type;
    logic [4:0] latch_x, latch_y;

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            pkt_state   <= PKT_IDLE;
            hs_tx_start <= 1'b0;
            hs_tx_data  <= 8'd0;
            latch_type  <= 2'd0;
            latch_x     <= 5'd0;
            latch_y     <= 5'd0;
        end else begin
            hs_tx_start <= 1'b0; // 預設只拉高 1 拍

            case (pkt_state)
                PKT_IDLE: begin
                    if (pitch_start) begin
                        // 鎖存這一球的資料，避免發送途中變動
                        latch_type <= pitch_type;
                        latch_x    <= aim_x;
                        latch_y    <= aim_y;
                        pkt_state  <= PKT_SEND_0;
                    end
                end

                PKT_SEND_0: begin
                    if (!hs_tx_busy) begin
                        hs_tx_data  <= {1'b0, latch_type, latch_x};
                        hs_tx_start <= 1'b1;
                        pkt_state   <= PKT_WAIT_0;
                    end
                end

                PKT_WAIT_0: begin
                    // 等第 1 包送完且不再 busy
                    if (!hs_tx_busy && !hs_tx_start) begin
                        pkt_state <= PKT_SEND_1;
                    end
                end

                PKT_SEND_1: begin
                    if (!hs_tx_busy) begin
                        hs_tx_data  <= {1'b1, 2'b00, latch_y};
                        hs_tx_start <= 1'b1;
                        pkt_state   <= PKT_IDLE;
                    end
                end
            endcase
        end
    end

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

    // 死區判斷（100MHz 域原始訊號）
    logic up_raw, down_raw, left_raw, right_raw;
    assign up_raw    = (jstk_y_axis < 8'd116);
    assign down_raw  = (jstk_y_axis > 8'd140);
    assign left_raw  = (jstk_x_axis > 10'd552);
    assign right_raw = (jstk_x_axis < 10'd472);

    // 搖桿方向 CDC 兩級同步器（100MHz -> 25MHz）
    logic up_meta, down_meta, left_meta, right_meta;
    logic up, down, left, right;
    always_ff @(posedge clk_25m) begin
        if (rst) begin
            up_meta    <= 1'b0; up    <= 1'b0;
            down_meta  <= 1'b0; down  <= 1'b0;
            left_meta  <= 1'b0; left  <= 1'b0;
            right_meta <= 1'b0; right <= 1'b0;
        end else begin
            up_meta    <= up_raw;    up    <= up_meta;
            down_meta  <= down_raw;  down  <= down_meta;
            left_meta  <= left_raw;  left  <= left_meta;
            right_meta <= right_raw; right <= right_meta;
        end
    end

    // 板機鍵除彈跳與上升沿偵測（25MHz 域）
    logic enter;
    logic btn_meta, btn_sync, btn_debounced, btn_prev;
    logic [18:0] btn_count;
    localparam integer BTN_DEBOUNCE_CYCLES = 250_000;

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            btn_meta      <= 1'b0;
            btn_sync      <= 1'b0;
            btn_debounced <= 1'b0;
            btn_prev      <= 1'b0;
            btn_count     <= 19'd0;
        end else begin
            btn_meta <= jstk_btn[0];
            btn_sync <= btn_meta;
            btn_prev <= btn_debounced;

            if (btn_sync == btn_debounced) begin
                btn_count <= 19'd0;
            end else if (btn_count == BTN_DEBOUNCE_CYCLES - 1) begin
                btn_debounced <= btn_sync;
                btn_count     <= 19'd0;
            end else begin
                btn_count <= btn_count + 19'd1;
            end
        end
    end
    assign enter = btn_debounced && !btn_prev;

    // 3. VGA 時序控制
    logic       hsync_raw, vsync_raw;
    logic       video_on, frame_tick;
    logic [9:0] px, py;

    vga_sync u_vga (
        .clk_25m    (clk_25m),
        .rst        (rst),
        .hsync      (hsync_raw),
        .vsync      (vsync_raw),
        .video_on   (video_on),
        .px         (px),
        .py         (py),
        .frame_tick (frame_tick)
    );

    // 將 hsync / vsync 延遲 1 拍，與 renderer 內的 BRAM 輸出對齊
    always_ff @(posedge clk_25m) begin
        if (rst) begin
            hsync <= 1'b1;
            vsync <= 1'b1;
        end else begin
            hsync <= hsync_raw;
            vsync <= vsync_raw;
        end
    end

    // 4. 投手狀態機
    logic [1:0] pitch_type;
    logic [4:0] aim_x, aim_y;
    logic       pitch_start, pitch_done;

    pitcher_test u_pitcher (
        .clk         (clk_25m),
        .rst         (rst),
        .tick_60hz   (frame_tick),
        .up          (up),
        .down        (down),
        .left        (left),
        .right       (right),
        .enter       (enter),
        .pitch_done  (pitch_done),
        .pitch_type  (pitch_type),
        .aim_x       (aim_x),
        .aim_y       (aim_y),
        .pitch_start (pitch_start),
        .LED         (LED)
    );

<<<<<<< HEAD
    // 5. 軌跡計算
    logic signed [10:0] ball_x, ball_y;
    logic [5:0]         ball_r;
    logic               pitch_active;

    trajectory_test u_traj (
        .clk          (clk_25m),
        .rst          (rst),
        .frame_tick   (frame_tick),
=======
    // ==========================================
    // 4. 投球軌跡運算
    // ==========================================
    // 當 pitcher 進入 STATE_WAIT (3'd4) 時發出 1-cycle pitch_start 脈衝
    logic [2:0] prev_state;
    always_ff @(posedge clk) begin
        if (rst) prev_state <= 3'd0;
        else     prev_state <= UI_state;
    end
    logic pitch_start;
    assign pitch_start = (UI_state == 3'd4) && (prev_state != 3'd4);

    logic pitch_active, pitch_done;

    logic signed [10:0] ball_x, ball_y;
    logic        [5:0]  ball_r;

    trajectory_pitcher u_trajectory (
        .clk          (clk),
        .rst          (rst),
        .frame_tick   (tick_60hz),
>>>>>>> 16d5ff891b5e9d03b82b09ab572cf96b7ac6811f
        .pitch_start  (pitch_start),
        .pitch_type   (pitch_type),
        .aim_x        (aim_x),
        .aim_y        (aim_y),
        .ball_x       (ball_x),
        .ball_y       (ball_y),
        .ball_r       (ball_r),
        .pitch_active (pitch_active),
        .pitch_done   (pitch_done)
    );

    // 6. 畫面渲染
    renderer u_render (
        .clk_25m      (clk_25m),
        .video_on     (video_on),
        .px           (px),
        .py           (py),
        .aim_x        (aim_x),
        .aim_y        (aim_y),
        .ball_x       (ball_x),
        .ball_y       (ball_y),
        .ball_r       (ball_r), 
        .pitch_active (pitch_active), 
        .vga_r        (vga_r), 
        .vga_g        (vga_g), 
        .vga_b        (vga_b) 
    ); 
endmodule

module vga_sync (
    input  logic       clk_25m,
    input  logic       rst,
    output logic       hsync,
    output logic       vsync,
    output logic       video_on,
    output logic [9:0] px,        // 0 ~ 639
    output logic [9:0] py,        // 0 ~ 479
    output logic       frame_tick // 每幀進入 blanking 時拉高 1 個 clock
);
    localparam H_DISPLAY = 640;
    localparam H_FRONT   = 16;
    localparam H_SYNC    = 96;
    localparam H_BACK    = 48;
    localparam H_TOTAL   = 800;

    localparam V_DISPLAY = 480;
    localparam V_FRONT   = 10;
    localparam V_SYNC    = 2;
    localparam V_BACK    = 33;
    localparam V_TOTAL   = 525;

    logic [9:0] h_cnt, v_cnt;

    always_ff @(posedge clk_25m) begin
        if (rst) begin
            h_cnt <= 10'd0;
            v_cnt <= 10'd0;
        end else begin
            if (h_cnt == H_TOTAL - 1) begin
                h_cnt <= 10'd0;
                if (v_cnt == V_TOTAL - 1)
                    v_cnt <= 10'd0;
                else
                    v_cnt <= v_cnt + 10'd1;
            end else begin
                h_cnt <= h_cnt + 10'd1;
            end
        end
    end

    assign hsync      = ~(h_cnt >= (H_DISPLAY + H_FRONT) && h_cnt < (H_DISPLAY + H_FRONT + H_SYNC));
    assign vsync      = ~(v_cnt >= (V_DISPLAY + V_FRONT) && v_cnt < (V_DISPLAY + V_FRONT + V_SYNC));
    assign video_on   = (h_cnt < H_DISPLAY) && (v_cnt < V_DISPLAY);
    assign px         = h_cnt;
    assign py         = v_cnt;
    assign frame_tick = (h_cnt == 10'd0) && (v_cnt == V_DISPLAY);
endmodule