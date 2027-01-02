// SPDX-License-Identifier: GPL-3.0-or-later
// crt15k: gives the analog output to MiSTer's scaler while a program uses an SVGA framebuffer mode, which
// has no 15 kHz raster (OSD "Scaler for SVGA", off by default), and takes it back afterwards.
//
//  * svga has to keep its value for a whole count (about 0.1 s) before anything moves: a mode set writes
//    the registers behind it one after the other.
//  * The two steps are a count apart.  Going over, the scaler takes the port first, then the VGA leaves its
//    TV timing; coming back, the TV raster runs first, then it gets the port.  So the port never carries
//    the VGA's own 31 kHz raster.
//  * svga does not depend on the outputs (vga_flags come from registers that programs write): no loop.
module svga_switch #(parameter W = 22)
(
	input      clk,
	input      auto,       // the setting
	input      svga,       // an SVGA framebuffer mode is on
	output reg scaler = 0, // the analog port shows the scaler's picture
	output reg tv_off = 0  // no TV raster is needed
);

reg         want = 0;
reg         on = 0, on_d = 0;
reg [W-1:0] cnt = 0;

always @(posedge clk) begin
	want <= auto & svga;
	if ((auto & svga) != want || (want == on && on == on_d)) cnt <= 0;
	else cnt <= cnt + 1'd1;
	if (&cnt) begin
		on   <= want;
		on_d <= on;
	end
	scaler <= on | on_d;
	tv_off <= on & on_d;
end

endmodule
