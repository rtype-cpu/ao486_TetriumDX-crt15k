// SPDX-License-Identifier: GPL-3.0-or-later
// The mouse port of ps2.v with the device side of hps_io.sv.  OLD: the port read as before the fix
module top(input clk, input rst_n, input [3:0] a, input rd, input wr, input [7:0] wd, output [7:0] q,
  input poll, output reg [8:0] pd, input we, input [7:0] mw, output [3:0] st, output hd);
 reg [11:0] c=0; reg ck=0; always @(posedge clk) begin c<=c+1'd1; if(c==2000) begin c<=0; ck<=~ck; end end
 wire dc,dd,hc,hdt; wire [8:0] r; reg mrd=0;
 always @(posedge clk) begin mrd<=0; if(poll) begin pd<=r; mrd<=`ifdef OLD 1'b1 `else r[8] `endif ; end end
 ps2_device d(.clk_sys(clk),.wdata(mw),.we(we),.ps2_clk(ck),.ps2_clk_out(dc),.ps2_dat_out(dd),.tx_empty(),.ps2_clk_in(hc),.ps2_dat_in(hdt),.rdata(r),.rd(mrd));
 ps2 p(.clk(clk),.rst_n(rst_n),.irq_keyb(),.irq_mouse(),.io_address(a),.io_read(rd),.io_readdata(q),.io_write(wr),.io_writedata(wd),.io_cs(1'b1),.ctl_cs(1'b0),
  .output_a20_enable(),.output_reset_n(),.a20_enable(),.ps2_kbclk(1'b1),.ps2_kbdat(1'b1),.ps2_kbclk_out(),.ps2_kbdat_out(),.ps2_mouseclk(dc),.ps2_mousedat(dd),.ps2_mouseclk_out(hc),.ps2_mousedat_out(hdt));
 assign st=p.mouse_state; assign hd=r[8];
endmodule
