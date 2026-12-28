module handshake #(
    parameter WIDTH = 8
)(
    input  logic             clk,
    input  logic             rst,
    //data from self
    input  logic             tx_start,
    input  logic [WIDTH-1:0] tx_data,
    output logic             tx_busy,
    //transmit data to other
    output logic             pmod_valid,
    output logic [WIDTH-1:0] pmod_rx_data,
    input  logic             pmod_ack_in,



    //data to self
    output logic             rx_start,
    output logic [WIDTH-1:0] rx_data, 
    //receive data from other
    input  logic             pmod_valid_in,
    input  logic [WIDTH-1:0] pmod_tx_data,
    output logic             pmod_ack_out
);
    logic pmod_ack_in_sync, pmod_valid_in_sync;
    sync_2ff sync1(.clk(clk), .rst(rst), .data_in(pmod_ack_in), .data_out(pmod_ack_in_sync));
    sync_2ff sync2(.clk(clk), .rst(rst), .data_in(pmod_valid_in), .data_out(pmod_valid_in_sync));


    //transmit fsm
    parameter TX_IDLE     = 1'b0;
    parameter TX_WAIT_ACK = 1'b1;
    
    logic tx_state;

    always_ff @(posedge clk) begin
        if (rst) begin
            pmod_valid   <= 0;
            pmod_rx_data <= 0;
            tx_state     <= TX_IDLE;
        end else begin
            case(tx_state)
                TX_IDLE: begin
                    pmod_valid <= 0;
                    if (tx_start && ~pmod_ack_in_sync) begin
                        pmod_valid   <= 1;
                        pmod_rx_data <= tx_data;
                        tx_state     <= TX_WAIT_ACK;
                    end
                end
                TX_WAIT_ACK: begin
                    if (pmod_ack_in_sync) begin
                        pmod_valid <= 0;
                        tx_state   <= TX_IDLE;
                    end
                end
            endcase
        end
    end

    assign tx_busy = (tx_state != TX_IDLE) || pmod_ack_in_sync;

    //receive fsm
    parameter RX_IDLE     = 1'b0;
    parameter RX_HOLD_ACK = 1'b1;

    logic rx_state;

    always_ff @(posedge clk) begin
        if (rst) begin
            rx_start     <= 0;
            rx_data      <= 0;
            pmod_ack_out <= 0;
            rx_state     <= RX_IDLE;
        end else begin
            rx_start <= 0;
            case(rx_state)
                RX_IDLE: begin
                    pmod_ack_out <= 0;
                    if (pmod_valid_in_sync) begin
                        rx_start     <= 1;
                        rx_data      <= pmod_tx_data;
                        pmod_ack_out <= 1;
                        rx_state     <= RX_HOLD_ACK;
                    end
                end
                RX_HOLD_ACK: begin
                    if (~pmod_valid_in_sync) begin
                        pmod_ack_out <= 0;
                        rx_state     <= RX_IDLE;
                    end
                end
            endcase
        end
    end

endmodule

module sync_2ff #(
    parameter WIDTH = 1
)(
    input  logic             clk,
    input  logic             rst,
    input  logic [WIDTH-1:0] data_in,
    output logic [WIDTH-1:0] data_out
);

    logic [WIDTH-1:0] sync1, sync2;

    always_ff @(posedge clk) begin
        if (rst) begin
            sync1 <= 0;
            sync2 <= 0;
        end else begin
            sync1 <= data_in;
            sync2 <= sync1;
        end
    end

    assign data_out = sync2;

endmodule