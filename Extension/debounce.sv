module debounce #(
    parameter n = 16
)(
    input logic clk,
    input logic pb,
    output logic pb_debounced
);  
    logic clk_1k;
    clock_divider #(.n(16)) clock_divider_1k(
        .clk(clk),
        .clk_div(clk_1k)
    );

    logic [n-1:0] shift_reg;

    always_ff @(posedge clk_1k) begin
        shift_reg[n-1:1] <= shift_reg[n-2:0];
        shift_reg[0] <= pb;
    end

    assign pb_debounced = &shift_reg;
endmodule
