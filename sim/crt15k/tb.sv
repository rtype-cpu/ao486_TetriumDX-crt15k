`timescale 1ns/1ps
module tb;
reg clk = 0; always #5.5556 clk = ~clk;   // ~90 MHz
reg rst_n = 0;
reg [3:0] io_address = 0; reg io_write = 0; reg [7:0] io_writedata = 0;
reg io_b_cs = 0, io_c_cs = 0, io_d_cs = 0;
reg vstretch = 0, ilace_en = 0, vzoom = 0;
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
	.ilace_en(ilace_en), .doublescan(flags[3]), .force_safe(1'b0), .ilace_active(tv_ilace),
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

initial begin
	repeat(20) @(posedge clk); rst_n = 1;
	iow(1,2,8'h63);                         // misc: colour, 25 MHz clock, H-/V+
	seq(0,8'h03); seq(1,8'h01); seq(2,8'h0F); seq(4,8'h0E);
	crtc(8'h11,8'h0E);                      // unlock
	crtc(0,8'h5F); crtc(1,8'h4F); crtc(2,8'h50); crtc(3,8'h82); crtc(4,8'h54); crtc(5,8'h80);
	crtc(6,8'hBF); crtc(7,8'h1F); crtc(8,8'h00); crtc(9,8'h41); crtc(8'h10,8'h9C); crtc(8'h11,8'h8E);
	crtc(8'h12,8'h8F); crtc(8'h13,8'h28); crtc(8'h14,8'h40); crtc(8'h15,8'h96); crtc(8'h16,8'hB9); crtc(8'h17,8'hA3); crtc(8'h18,8'hFF);
	wait_frames(6); report("mode13h native 70Hz  ");
	vstretch = 1; wait_frames(6); report("mode13h padded 60Hz  ");
	vzoom = 1; wait_frames(6); report("mode13h Fill 60Hz    "); vzoom = 0;
	// 400-line mode (no doublescan, like text mode 03h's line structure), interlace requested
	crtc(9,8'h40); ilace_en = 1; wait_frames(8); report("400-line ilace 60Hz  ");
	ilace_en = 0; wait_frames(6); report("400-line linedrop 60Hz");
	vstretch = 0; ilace_en = 1; wait_frames(8); report("400-line ilace native ");
	$finish;
end
initial begin #2000000000; $display("TIMEOUT"); $finish; end
endmodule
