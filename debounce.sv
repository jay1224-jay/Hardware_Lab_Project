module debounce #(
    parameter integer STABLE_CYCLES = 1000000
) (
    output logic pb_debounced,
    input  logic pb,
    input  logic clk,
    input  logic reset
);

    localparam integer COUNTER_WIDTH =
        (STABLE_CYCLES <= 1) ? 1 : $clog2(STABLE_CYCLES);

    logic [COUNTER_WIDTH-1:0] stable_count;
    logic pb_meta, pb_sync;

    always_ff @(posedge clk) begin
        if (reset) begin
            pb_meta <= 1'b0;
            pb_sync <= 1'b0;
            pb_debounced <= 1'b0;
            stable_count <= '0;
        end else begin
            pb_meta <= pb;
            pb_sync <= pb_meta;

            if (pb_sync == pb_debounced) begin
                stable_count <= '0;
            end else if (stable_count == STABLE_CYCLES - 1) begin
                pb_debounced <= pb_sync;
                stable_count <= '0;
            end else begin
                stable_count <= stable_count + 1'b1;
            end
        end
    end

endmodule
