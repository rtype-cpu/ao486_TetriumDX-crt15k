`timescale 1ns/1ps
// rtl/soc/svga_switch.sv with a count of 64 clocks: the order of the steps, glitches, the setting
module tb;
reg clk = 0; always #5 clk = ~clk;
reg au = 0, sv = 0; wire sc, off; integer bad = 0, moves = 0; reg sc_q = 0, off_q = 0; time t_sc = 0, t_off = 0;
svga_switch #(.W(6)) dut(.clk(clk), .auto(au), .svga(sv), .scaler(sc), .tv_off(off));
always @(posedge clk) begin
	sc_q <= sc; off_q <= off;
	if (sc != sc_q) begin moves = moves + 1; t_sc = $time; end
	if (off != off_q) t_off = $time;
	if (off && !sc) bad = bad + 1;                                     // 31 kHz on the port
	if (off && !off_q && $time - t_sc < 600) bad = bad + 1;            // going over: the scaler first
	if (!sc && sc_q && $time - t_off < 600) bad = bad + 1;             // coming back: the TV raster first
end
task st(input a, input s, input integer n, input want, input [255:0] name); begin
	au = a; sv = s; repeat (n) @(posedge clk);
	if (sc !== want || off !== want) bad = bad + 1;
	$display("%0s: scaler %0d, TV off %0d%s", name, sc, off, (sc === want && off === want) ? "" : "  WRONG");
end endtask
integer i;
initial begin
	st(0, 1, 500, 0, "setting off, SVGA");        if (moves != 0) bad = bad + 1;
	st(0, 0, 50, 0, "no SVGA");
	for (i = 0; i < 40; i = i + 1) begin au = 1; sv = ~sv; repeat (7 + i) @(posedge clk); end
	st(1, 0, 300, 0, "flickering mode set");      if (moves != 0) bad = bad + 1;
	st(1, 1, 200, 1, "SVGA");
	for (i = 0; i < 20; i = i + 1) begin sv = ~sv; repeat (30) @(posedge clk); end
	st(1, 1, 200, 1, "flickering, still SVGA");   if (moves != 1) bad = bad + 1;
	st(1, 0, 200, 0, "back to 320x200");
	// leaving in the middle of a change, both ways, at every moment
	for (i = 1; i < 200; i = i + 1) begin sv = 1; repeat (i) @(posedge clk); sv = 0; repeat (i % 90 + 1) @(posedge clk); sv = 1; repeat (70) @(posedge clk); sv = 0; repeat (300) @(posedge clk); end
	st(1, 1, 200, 1, "SVGA"); st(0, 1, 200, 0, "setting off in SVGA");
	$display("%0s (%0d wrong)", bad == 0 ? "svga switch OK" : "svga switch FAILED", bad); $finish;
end
endmodule
