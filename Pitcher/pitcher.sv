module pitcher (
    input  logic       clk_25m, 
    input  logic       rst, 
    input  logic       tick_60hz,
    //joystick 
    input  logic       up, 
    input  logic       down, 
    input  logic       left, 
    input  logic       right,
    //buttons
    input  logic       btn_confirm, 
    input  logic       btn_cancel, 
    
    input  logic       pitch_done, 
    input  logic       next_pitch_pulse,
    output logic [1:0] pitch_type, 
    output logic [4:0] aim_x, 
    output logic [4:0] aim_y,
    output logic       pitch_start, 
    output logic [2:0] state_out
);
    typedef enum logic [2:0] {
        STATE_TYPE, 
        STATE_AIM, 
        STATE_SEND, 
        STATE_WAIT, 
        STATE_CONFIRM, 
        STATE_WAIT_NEXT
    }state_t;

    state_t state; 
    logic [2:0] aim_div;

    always_ff @(posedge clk_25m) begin
        if (rst) begin  
            state <= STATE_TYPE; 
            pitch_type <= 2'd0; 
            aim_x <= 5'd16; 
            aim_y <= 5'd16; 
            pitch_start <= 1'b0; 
            aim_div <= 3'd0; 
        end else begin
            pitch_start <= 1'b0;
            case (state)
                STATE_TYPE: begin
                    aim_div <= 3'd0;
                    if (up) begin 
                        pitch_type <= 2'd0; 
                        state <= STATE_CONFIRM; 
                    end else if (left) begin 
                        pitch_type <= 2'd1; 
                        state <= STATE_CONFIRM; 
                    end else if (down) begin 
                        pitch_type <= 2'd2; 
                        state <= STATE_CONFIRM; 
                    end
                    else if (right) begin 
                        pitch_type <= 2'd3; 
                        state <= STATE_CONFIRM; 
                    end
                end
                STATE_CONFIRM: begin
                    if (btn_confirm) begin 
                        aim_x <= 5'd16; 
                        aim_y <= 5'd16; 
                        state <= STATE_AIM; 
                    end else if (btn_cancel) state <= STATE_TYPE;
                end
                STATE_AIM: begin
                    if (tick_60hz) begin
                        if (aim_div == 3'd5) begin
                            aim_div <= 3'd0;
                            if (up && aim_y > 5'd0) aim_y <= aim_y - 5'd1;
                            if (down && aim_y < 5'd31) aim_y <= aim_y + 5'd1;
                            if (left && aim_x > 5'd0) aim_x <= aim_x - 5'd1;
                            if (right && aim_x < 5'd31) aim_x <= aim_x + 5'd1;
                        end else aim_div <= aim_div + 3'd1;
                    end
                    if (btn_confirm) state <= STATE_SEND;
                end
                STATE_SEND: begin 
                    pitch_start <= 1'b1; 
                    state <= STATE_WAIT; 
                end
                STATE_WAIT: if (pitch_done) state <= STATE_WAIT_NEXT;
                STATE_WAIT_NEXT: if (next_pitch_pulse) state <= STATE_TYPE;
                default: state <= STATE_TYPE;
            endcase
        end
    end
    assign state_out = state;
endmodule