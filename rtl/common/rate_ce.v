// Clock enable "inc" times in "rate" clocks on average (inc <= rate), spread evenly.
// The sum is kept as its distance from the rate, so one adder does the step, the comparison and the
// wrap. Same pattern as "sum += inc; if (sum >= rate) {sum -= rate; ce = 1}", a clock later.
module rate_ce #(parameter W = 28)
(
	input              clk,
	input              restart,   // sum = 0
	input      [W-1:0] inc,
	input      [W-1:0] rate,
	output             ce
);

reg  [W:0] acc = 0;
assign ce = ~acc[W];
always @(posedge clk) acc <= restart ? {1'b1, ~rate} + 1'd1 : acc + {1'b0, inc} - ({1'b0, rate} & {W+1{~acc[W]}});

endmodule
