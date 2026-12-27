module pitcher (
    input  logic        clk, 
    input  logic        rst,
    input  logic        tick_60hz,
    input  logic        enable,
    //joystick.sv
    input  logic        up,
    input  logic        down,
    input  logic        left,
    input  logic        right,
    input  logic        enter,
    //handshake.sv
    input  logic        tx_busy, 
    output logic        tx_start,
    output logic [11:0] tx_data,
    
    input  logic        rx_start,
    input  logic [11:0] rx_data,
    //vga.sv / trajectory_pitcher.sv
    output logic [2:0]  UI_state,     //VGA根據投手狀態切換畫面
    output logic [1:0]  pitch_type,   //0: 直球、1: 曲球、2: 指叉球、3: 伸卡球
    output logic [4:0]  aim_x,
    output logic [4:0]  aim_y,
    output logic [3:0]  circle_val,   //縮圈：15最大、0最小
    output logic [2:0]  accuracy_val, //實際精準度：7最差、0最好

    //vga.sv
    output logic [1:0]  balls,        //壞球(0-3)
    output logic [1:0]  strikes,      //好球(0-2)
    output logic [1:0]  outs,         //出局數(0-2)
    output logic [2:0]  bases,        //壘包(000-111)
    output logic [3:0]  score,
    output logic [2:0]  result, 
    output logic [2:0]  zone,
    output logic        half_inning_end
);
    //state
    parameter STATE_TYPE     = 3'd0;
    parameter STATE_AIM      = 3'd1;
    parameter STATE_CIRCLE   = 3'd2;
    parameter STATE_SEND_AIM = 3'd3;
    parameter STATE_WAIT     = 3'd4;
    parameter STATE_UPDATE   = 3'd5;
    parameter STATE_SHOW     = 3'd6;

    logic [2:0] state;

    assign UI_state = state;
    //pitch type
    parameter PITCH_4SEAM  = 2'd0;
    parameter PITCH_CURVE  = 2'd1;
    parameter PITCH_SPLIT  = 2'd2;
    parameter PITCH_SINKER = 2'd3;
    //result
    parameter RESULT_BALL   = 3'd0;
    parameter RESULT_STRIKE = 3'd1;
    parameter RESULT_OUT    = 3'd2;
    parameter RESULT_1B     = 3'd3;
    parameter RESULT_2B     = 3'd4;
    parameter RESULT_3B     = 3'd5;
    parameter RESULT_HR     = 3'd6;
    //counter
    logic [3:0] type_hold_cnt; // 15/60 = 0.25秒
    logic [3:0] move_cd;       
    logic       circle_cd;
    logic       tx_busy_seen;
    logic       aim_packet_sent;
    logic [6:0] show_cnt;

    always_ff @(posedge clk) begin
        if (rst || !enable) begin
            state           <= STATE_TYPE;
            tx_start        <= 1'b0;
            tx_data         <= 12'd0;
            pitch_type      <= PITCH_4SEAM;
            aim_x           <= 5'd16;
            aim_y           <= 5'd16;
            circle_val      <= 4'd15;
            accuracy_val    <= 3'd7;
            type_hold_cnt   <= 4'd0;
            move_cd         <= 4'd0;
            circle_cd       <= 1'b0;
            tx_busy_seen    <= 1'b0;
            aim_packet_sent <= 1'b0;
            show_cnt        <= 7'd0;
            balls           <= 2'd0;
            strikes         <= 2'd0;
            outs            <= 2'd0;
            bases           <= 3'd0;
            score           <= 4'd0;
            result          <= 3'd0;
            zone            <= 3'd0;
            half_inning_end <= 1'b0;
        end else begin
            tx_start        <= 1'b0;
            half_inning_end <= 1'b0;

            if (tick_60hz && (move_cd != 4'd0)) begin
                move_cd <= move_cd - 4'd1;
            end
            case(state)
                STATE_TYPE: begin
                    if (up || down || left || right) begin
                        if (up) begin
                            pitch_type <= PITCH_4SEAM;
                        end else if (left) begin
                            pitch_type <= PITCH_CURVE;
                        end else if (down) begin
                            pitch_type <= PITCH_SPLIT;
                        end else if (right) begin
                            pitch_type <= PITCH_SINKER;
                        end

                        if (tick_60hz) begin
                            if (type_hold_cnt >= 4'd14) begin
                                type_hold_cnt <= 4'd0;
                                aim_x         <= 5'd16;
                                aim_y         <= 5'd16;
                                move_cd       <= 4'd15;
                                state         <= STATE_AIM;
                            end else begin
                                type_hold_cnt <= type_hold_cnt + 4'd1;
                            end
                        end
                    end else begin
                        type_hold_cnt <= 4'd0;
                    end
                end
                STATE_AIM: begin
                    if (tick_60hz && (move_cd == 4'd0) && (up || down || left || right)) begin
                        if (up    && aim_y > 5'd0) begin 
                            aim_y <= aim_y - 5'd1;
                        end
                        if (down  && aim_y < 5'd31) begin
                            aim_y <= aim_y + 5'd1;
                        end
                        if (left  && aim_x > 5'd0) begin
                            aim_x <= aim_x - 5'd1;
                        end
                        if (right && aim_x < 5'd31) begin
                            aim_x <= aim_x + 5'd1;
                        end
                        move_cd <= 4'd2;
                    end
                    if (enter) begin
                       circle_val <= 4'd15;
                       circle_cd  <= 1'b0;
                       state      <= STATE_CIRCLE; 
                    end
                end
                STATE_CIRCLE: begin
                    if (tick_60hz) begin
                        if (circle_cd == 1'b1) begin
                            circle_cd <= ~circle_cd;
                            if (circle_val == 4'd0) begin
                                aim_x <= 5'd16;
                                aim_y <= 5'd16;
                                if (!tx_busy) begin
                                    accuracy_val <= circle_val[3:1];
                                    tx_data  <= {7'd0, circle_val[3:1], pitch_type};
                                    tx_start <= 1'b1;
                                    tx_busy_seen <= 1'b0;
                                    aim_packet_sent <= 1'b0;
                                    state    <= STATE_SEND_AIM;
                                end
                            end else begin
                                circle_val <= circle_val - 4'd1;
                            end
                        end else begin
                            circle_cd <= ~circle_cd;
                        end
                    end
                    if (enter && !tx_busy) begin
                        accuracy_val <= circle_val[3:1];
                        tx_data      <= {7'd0, circle_val[3:1], pitch_type};
                        tx_start     <= 1'b1;
                        tx_busy_seen <= 1'b0;
                        aim_packet_sent <= 1'b0;
                        state        <= STATE_SEND_AIM;
                    end
                end
                STATE_SEND_AIM: begin
                    if (tx_busy) begin
                        tx_busy_seen <= 1'b1;
                    end else if (tx_busy_seen) begin
                        tx_busy_seen <= 1'b0;
                        if (!aim_packet_sent) begin
                            tx_data         <= {2'd0, aim_x, aim_y};
                            tx_start        <= 1'b1;
                            aim_packet_sent <= 1'b1;
                        end else begin
                            state <= STATE_WAIT;
                        end
                    end
                end
                STATE_WAIT: begin
                    if (rx_start) begin
                        result <= rx_data[5:3];
                        zone   <= rx_data[2:0];
                        state  <= STATE_UPDATE;
                    end
                end
                STATE_UPDATE: begin
                    case(result)
                        RESULT_BALL: begin
                            if (balls == 2'd3) begin
                                balls   <= 2'd0;
                                strikes <= 2'd0;
                                score <= score + bases[2];
                                bases <= {bases[1], bases[0], 1'b1};
                            end else begin
                                balls <= balls + 2'd1;
                            end
                        end
                        RESULT_STRIKE: begin
                            if (strikes == 2'd2) begin
                                balls   <= 2'd0;
                                strikes <= 2'd0;
                                outs    <= outs + 2'd1;
                            end else begin
                                strikes <= strikes + 2'd1;
                            end
                        end
                        RESULT_OUT: begin
                            balls   <= 2'd0;
                            strikes <= 2'd0;
                            outs    <= outs + 2'd1;
                        end
                        RESULT_1B: begin
                            balls   <= 2'd0;
                            strikes <= 2'd0;
                            score   <= score + bases[2]; 
                            bases   <= {bases[1], bases[0], 1'b1};
                        end
                        RESULT_2B: begin
                            balls   <= 2'd0;
                            strikes <= 2'd0;
                            score   <= score + bases[2] + bases[1]; 
                            bases   <= {bases[0], 2'b10};
                        end
                        RESULT_3B: begin
                            balls   <= 2'd0;
                            strikes <= 2'd0;
                            score   <= score + bases[2] + bases[1] + bases[0];
                            bases   <= 3'b100;
                        end
                        RESULT_HR: begin
                            balls   <= 2'd0;
                            strikes <= 2'd0;
                            score   <= score + bases[2] + bases[1] + bases[0] + 4'd1;
                            bases   <= 3'b000; 
                        end
                    endcase
                    show_cnt <= 7'd0;                      
                    state    <= STATE_SHOW;
                end
                STATE_SHOW: begin
                    if (tick_60hz) begin
                        if (show_cnt == 7'd90) begin
                            if (outs == 2'd3) begin
                                half_inning_end <= 1'b1;
                            end
                            state <= STATE_TYPE;
                        end else begin
                            show_cnt <= show_cnt + 7'd1;
                        end
                    end
                end
            endcase
        end
    end 
endmodule