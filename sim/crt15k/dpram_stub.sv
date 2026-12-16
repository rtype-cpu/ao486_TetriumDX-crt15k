module dpram_difclk #(parameter addr_width_a=8, data_width_a=8, addr_width_b=8, data_width_b=8, parameter mem_init_file=" ")
(
	input clk_a, input clk_b,
	input [addr_width_a-1:0] address_a, input [data_width_a-1:0] data_a, input enable_a, input wren_a, output reg [data_width_a-1:0] q_a, input cs_a,
	input [addr_width_b-1:0] address_b, input [data_width_b-1:0] data_b, input enable_b, input wren_b, output reg [data_width_b-1:0] q_b, input cs_b
);
reg [data_width_a-1:0] mem [0:(1<<addr_width_a)-1];
always @(posedge clk_a) if (enable_a) begin if (wren_a & cs_a) mem[address_a] <= data_a; q_a <= mem[address_a]; end
always @(posedge clk_b) if (enable_b) begin if (wren_b & cs_b) mem[address_b] <= data_b; q_b <= mem[address_b]; end
endmodule
