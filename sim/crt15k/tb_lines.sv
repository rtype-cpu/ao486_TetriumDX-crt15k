`timescale 1ns/1ps
module tb;
reg clk = 0; always #5.5556 clk = ~clk;   // ~90 MHz
reg rst_n = 0;
reg [3:0] io_address = 0; reg io_write = 0; reg [7:0] io_writedata = 0;
reg io_b_cs = 0, io_c_cs = 0, io_d_cs = 0;
reg fb_en = 0; reg vstretch = 1, ilace_en = 0, vzoom = 0;
wire tv_ilace;
wire ce, blank_n, hs, vs; wire [7:0] r,g,b; wire [3:0] flags;

vga vga(
	.clk_sys(clk), .rst_n(rst_n),
	.io_address(io_address), .io_read(1'b0), .io_readdata(), .io_write(io_write), .io_writedata(io_writedata),
	.io_b_cs(io_b_cs), .io_c_cs(io_c_cs), .io_d_cs(io_d_cs),
	.mem_address(17'd0), .mem_read(1'b0), .mem_readdata(), .mem_write(1'b0), .mem_writedata(8'd0),
	.irq(), .clk_vga(clk), .clock_rate_vga(28'd90000000),
	.vga_ce(ce), .vga_f60(1'b0), .vga_memmode(), .vga_blank_n(blank_n), .vga_off(),
	.vga_horiz_sync(hs), .vga_vert_sync(vs), .vga_r(r), .vga_g(g), .vga_b(b),
	.vga_pal_d(), .vga_pal_a(), .vga_pal_we(), .vga_start_addr(), .vga_wr_seg(), .vga_rd_seg(),
	.vga_width(), .vga_stride(), .vga_height(), .vga_flags(flags),
	.vga_lores(1'b0), .vga_border(1'b0),
	.vga_tvmode(1'b1), .vga_vstretch(vstretch), .vga_vodd(tv_ilace), .vga_tvtext8(1'b0), .vga_tvsqueeze(1'b0), .vga_vzoom(vzoom)
);

wire c_hs, c_vs, c_de; wire [7:0] cr,cg,cb;
video_cleaner vc(.clk_vid(clk), .ce_pix(ce), .R(r), .G(g), .B(b), .HSync(hs), .VSync(vs), .HBlank(1'b0), .VBlank(1'b0),
	.DE_in(blank_n), .interlace(1'b0), .f1(1'b0),
	.VGA_R(cr), .VGA_G(cg), .VGA_B(cb), .VGA_VS(c_vs), .VGA_HS(c_hs), .VGA_DE(), .HBlank_out(), .VBlank_out(), .DE_out(c_de));

wire t_hs, t_vs, t_de; wire [7:0] tr,tg,tb_;
vga_tv15 #(.CLK_RATE(90000000)) tv(.clk(clk), .reset(~rst_n), .enable(1'b1), .hpos(3'd0), .vpos(3'd0),
	.ilace_en(ilace_en), .doublescan(flags[3]), .force_safe(fb_en), .ilace_active(tv_ilace),
	.ce(ce), .r(cr), .g(cg), .b(cb), .hs(c_hs), .vs(c_vs), .de(c_de),
	.alt_en(), .alt_ce(t_ce), .alt_r(tr), .alt_g(tg), .alt_b(tb_), .alt_hs(t_hs), .alt_vs(t_vs), .alt_de(t_de));

task iow(input [1:0] blk, input [3:0] a, input [7:0] d);
begin
	@(posedge clk); io_address <= a; io_writedata <= d; io_write <= 1;
	io_b_cs <= (blk==0); io_c_cs <= (blk==1); io_d_cs <= (blk==2);
	@(posedge clk); io_write <= 0; io_b_cs <= 0; io_c_cs <= 0; io_d_cs <= 0;
	@(posedge clk); @(posedge clk);
end
endtask
task crtc(input [7:0] i, input [7:0] d); begin iow(2,4,i); iow(2,5,d); end endtask
task seq(input [7:0] i, input [7:0] d); begin iow(1,4,i); iow(1,5,d); end endtask

// ---- dots per line as the HDMI scaler counts them: with the raster's own pixel enable (must be the
// same in every line) and with the VGA's
wire t_ce;
integer nt=0, nv=0, nt_lo=99999, nt_hi=0, nv_lo=99999, nv_hi=0;
reg t_de_q=0;
always @(posedge clk) begin
	t_de_q <= t_de;
	if (t_de) begin nt <= (t_de_q ? nt : 0) + 32'(t_ce); nv <= (t_de_q ? nv : 0) + 32'(ce); end
	else if (t_de_q) begin
		if (nt < nt_lo) nt_lo <= nt; if (nt > nt_hi) nt_hi <= nt;
		if (nv < nv_lo) nv_lo <= nv; if (nv > nv_hi) nv_hi <= nv;
	end
end
// ---- measurement of the 31k (cleaned) and 15k (tv) rasters
integer c_lines=0, c_frame=0, t_lines=0, t_frame=0, t_de_lines=0, t_de_cnt=0;
integer cyc=0, t_last_hs=0, t_hs_per=0, t_last_vs=0, t_vs_per=0;
reg c_hs_r=0, c_vs_r=0, t_hs_r=0, t_vs_r=0, t_de_line=0;
always @(posedge clk) begin
	cyc <= cyc + 1;
	c_hs_r <= c_hs; c_vs_r <= c_vs; t_hs_r <= t_hs; t_vs_r <= t_vs;
	if (c_hs & ~c_hs_r) c_lines <= c_lines + 1;
	if (c_vs & ~c_vs_r) begin c_frame <= c_lines; c_lines <= 0; end
	if (t_de) t_de_line <= 1;
	if (t_hs & ~t_hs_r) begin
		t_lines <= t_lines + 1; t_hs_per <= cyc - t_last_hs; t_last_hs <= cyc;
		if (t_de_line) t_de_cnt <= t_de_cnt + 1; t_de_line <= 0;
	end
	if (t_vs & ~t_vs_r) begin
		t_frame <= t_lines; t_lines <= 0; t_de_lines <= t_de_cnt; t_de_cnt <= 0;
		t_vs_per <= cyc - t_last_vs; t_last_vs <= cyc;
	end
end

integer n_ce=0,n_hs=0,n_vs=0; reg hs_q=0,vs_q=0;
always @(posedge clk) begin hs_q<=hs; vs_q<=vs; if(ce) n_ce<=n_ce+1; if(hs!=hs_q) n_hs<=n_hs+1; if(vs!=vs_q) n_vs<=n_vs+1; end
task report(input [255:0] name);
begin
	$display("ce=%0d hs_t=%0d vs_t=%0d vcnt=%0d vtot=%0d htot=%0d", n_ce,n_hs,n_vs,vga.vert_cnt,vga.vert_total,vga.horiz_total); $display("%0s: VGA rows/frame=%0d | TV line=%0d clk (%0.2f kHz) lines/frame=%0d picture lines=%0d frame=%0.2f Hz convert=%0d ilace=%0d",
		name, c_frame, t_hs_per, 90000.0/t_hs_per, t_frame, t_de_lines, 90000000.0/t_vs_per, tv.convert, tv_ilace);
	$display("   dots per line: own enable %0d to %0d%s, VGA enable %0d to %0d", nt_lo, nt_hi, nt_lo == nt_hi ? "" : "  UNEVEN", nv_lo, nv_hi);
end
endtask

task wait_frames(input integer n); integer k; begin for (k=0;k<n;k=k+1) begin @(posedge t_vs); if (k == n-3) begin nt_lo=99999; nt_hi=0; nv_lo=99999; nv_hi=0; end end end endtask

// ---- every line of the analog output: hsync to hsync, in clocks of 90 MHz (5720 = 15.73 kHz)
integer m_n=0, m_min=999999, m_max=0, m_short=0, m_long=0, m_last=0; reg m_first=1;
integer tot_short=0, tot_n=0, m_stretch=0;
always @(posedge clk) if (rst_n && t_hs & ~t_hs_r) begin
	if (!m_first) begin
		m_n = m_n+1; tot_n = tot_n+1;
		if (cyc-m_last < m_min) m_min = cyc-m_last;
		if (cyc-m_last > m_max) m_max = cyc-m_last;
		if (cyc-m_last < 5400) begin m_short = m_short+1; m_stretch = m_stretch+1; end   // above 16.7 kHz
		else m_stretch = 0;
		if (cyc-m_last > 6000) m_long = m_long+1;
		if (m_stretch > tot_short) tot_short = m_stretch;
	end
	m_first = 0; m_last = cyc;
end
task clr; begin m_n=0; m_min=999999; m_max=0; m_short=0; m_long=0; end endtask
task rep(input [319:0] name);
	$display("%0s: %0d lines, %0d to %0d clk (%0.2f to %0.2f kHz), short %0d long %0d; lines/frame %0d, %0.2f Hz, %s",
		name, m_n, m_min, m_max, 90000.0/m_max, 90000.0/m_min, m_short, m_long, t_frame, 90000000.0/t_vs_per, (tv.convert & ~fb_en) ? "picture" : "safe raster");
endtask
task frames(input integer n); repeat(n) @(posedge t_vs); endtask
task settle(input [319:0] name); begin frames(6); $write("  change "); rep(name); clr; frames(5); $write("  steady "); rep(name); clr; end endtask
task regs(input [7:0] misc, input [7:0] s1, input [7:0] s4, input [199:0] c); integer k; begin
	iow(1,2,misc); seq(1,s1); seq(4,s4); crtc(8'h11,8'h0E);
	for (k=0;k<25;k=k+1) crtc(k[7:0], c[199-8*k -: 8]);
end endtask
initial begin
	repeat(20) @(posedge clk); rst_n = 1;
	settle("power-on, nothing programmed");
	regs(8'h67,8'h00,8'h02,200'h5F4F50825581BF1F004F0D0E00000000_9C8E8F281F96B9A3FF); settle("text 80x25");
	regs(8'h63,8'h01,8'h0E,200'h5F4F50825480BF1F004100000000_0000_9C8E8F284096B9A3FF); settle("mode 13h");
	regs(8'hE3,8'h01,8'h06,200'h5F4F508254800D3E004100000000_0000_EAACDF2800E706E3FF); settle("Mode X 320x240");
	regs(8'hE3,8'h01,8'h06,200'h5F4F508254800B3E004000000000_0000_EA8CDF2800E704E3FF); settle("640x480");
	fb_en = 1; settle("SVGA framebuffer, 31 kHz inside");
	regs(8'hE3,8'h01,8'h06,200'h7F6364826A1A72F0006000000000_0000_588C57320058_72E3FF); settle("SVGA framebuffer, other timing inside");
	fb_en = 0; settle("same timing without the framebuffer");
	regs(8'h67,8'h00,8'h02,200'h5F4F50825581BF1F004F0D0E00000000_9C8E8F281F96B9A3FF); settle("back to text");
	vstretch = 0; settle("text, native 70 Hz option");
	$display("longest run of short lines: %0d of %0d lines", tot_short, tot_n);
	$finish;
end
initial begin #2000000000; #2000000000; #2000000000; $display("TIMEOUT"); $finish; end
endmodule
