module timer #(
    parameter COUNT = 100_000_000
)(
    input logic clk,
    input logic rst,
    input logic enable,
    output logic tick
);
    logic [31:0] num, next_num;
    logic next_tick;
    always_ff @( posedge clk, posedge rst ) begin
        if (rst) begin
            num <= 32'd0;
            tick <= 0;
        end else begin
            num <= next_num;
            tick <= next_tick;
        end
    end
    always_comb begin 
        next_tick = tick;
        if (enable) begin
            if (num == COUNT - 1) begin
                next_num = 32'd0;
                next_tick = ~tick;
            end else begin
                next_num = num + 1;
            end
        end else begin
            next_num = 32'd0;
        end
    end
endmodule