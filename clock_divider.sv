module clock_divider #(
    parameter n = 27
)(
    input  logic clk,
    output logic clk_div
);

    logic [n-1:0] num = '0;

    always_ff @(posedge clk) begin
        num <= num + 1'b1;
    end

    assign clk_div = num[n-1];

endmodule