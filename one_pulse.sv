module one_pulse (
    input  logic clk,
    input  logic reset,
    input  logic pb_in,
    output logic pb_out
);

    logic pb_in_delay;

    always_ff @(posedge clk) begin
        if (reset) begin
            pb_in_delay <= 1'b0;
            pb_out <= 1'b0;
        end else begin
            pb_out <= pb_in && !pb_in_delay;
            pb_in_delay <= pb_in;
        end
    end

endmodule
