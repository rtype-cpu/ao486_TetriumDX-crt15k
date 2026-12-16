`timescale 1ns/1ps
module tb;
reg clk = 0; always #5.5556 clk = ~clk;   // ~90 MHz
reg rst_n = 0;
reg [3:0] io_address = 0; reg io_write = 0; reg [7:0] io_writedata = 0;
reg io_b_cs = 0, io_c_cs = 0, io_d_cs = 0;
reg vstretch = 0, ilace_en = 0, text8 = 1, squeeze = 0;
reg [7:0] font16 [0:4095];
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
	.vga_tvmode(1'b1), .vga_vstretch(vstretch), .vga_vodd(tv_ilace), .vga_tvtext8(text8), .vga_tvsqueeze(squeeze), .vga_vzoom(1'b0)
);

wire c_hs, c_vs, c_de; wire [7:0] cr,cg,cb;
video_cleaner vc(.clk_vid(clk), .ce_pix(ce), .R(r), .G(g), .B(b), .HSync(hs), .VSync(vs), .HBlank(1'b0), .VBlank(1'b0),
	.DE_in(blank_n), .interlace(1'b0), .f1(1'b0),
	.VGA_R(cr), .VGA_G(cg), .VGA_B(cb), .VGA_VS(c_vs), .VGA_HS(c_hs), .VGA_DE(), .HBlank_out(), .VBlank_out(), .DE_out(c_de));

wire t_hs, t_vs, t_de; wire [7:0] tr,tg,tb_;
vga_tv15 #(.CLK_RATE(90000000)) tv(.clk(clk), .reset(~rst_n), .enable(1'b1), .hpos(3'd0), .vpos(3'd0),
	.ilace_en(ilace_en), .doublescan(flags[3]), .force_safe(1'b0), .ilace_active(tv_ilace),
	.ce(ce), .r(cr), .g(cg), .b(cb), .hs(c_hs), .vs(c_vs), .de(c_de),
	.alt_en(), .alt_r(tr), .alt_g(tg), .alt_b(tb_), .alt_hs(t_hs), .alt_vs(t_vs), .alt_de(t_de));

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
integer hmin=99999,hmax=0, dsmin=99999, dsmax=0, de_start=0, line_cyc=0, vs_pos_prev=0; reg t_de_r=0; reg seen=0;
integer bad_rd=0;
always @(posedge clk) begin
	t_de_r <= t_de;
	line_cyc <= (t_hs & ~t_hs_r) ? 0 : line_cyc + 1;
	if (t_hs & ~t_hs_r && tv.convert) begin if (t_hs_per>0 && cyc-t_last_hs>0) begin if (cyc - t_last_hs < hmin) hmin = cyc - t_last_hs; if (cyc - t_last_hs > hmax) hmax = cyc - t_last_hs; end end
	if (t_de & ~t_de_r && tv.convert) begin if (line_cyc < dsmin) dsmin = line_cyc; if (line_cyc > dsmax) dsmax = line_cyc; end
	// replay reading the bank being captured into
	if (tv.rep_on && tv.cap_phase && (tv.rep_bank == tv.cap_buf) && tv.convert) bad_rd = bad_rd + 1;
end
// pixel grid: clocks from the output hsync to each pixel step, summed per line; every
// line of a frame must give the same value (steady grid), and hsync periods must not wander
integer gsig=0, gmin=2147483647, gmax=0; reg [9:0] ridx_q=0;
always @(posedge clk) begin
	ridx_q <= tv.rep_idx;
	if (t_hs & ~t_hs_r) begin if (gsig>0 && tv.convert) begin if (gsig<gmin) gmin=gsig; if (gsig>gmax) gmax=gsig; end gsig=0; end
	else if (tv.rep_idx != ridx_q && tv.rep_on) gsig = gsig + line_cyc;
end
task stats; begin $display("   pixel grid signature min/max=%0d/%0d (equal = identical grid on every line)", gmin, gmax); gmin=2147483647; gmax=0; $display("   hs period min/max=%0d/%0d  DE start min/max=%0d/%0d  rd-collisions=%0d", hmin,hmax,dsmin,dsmax,bad_rd); hmin=99999;hmax=0;dsmin=99999;dsmax=0;bad_rd=0; end endtask
task report(input [255:0] name);
begin
	$display("ce=%0d hs_t=%0d vs_t=%0d vcnt=%0d vtot=%0d htot=%0d", n_ce,n_hs,n_vs,vga.vert_cnt,vga.vert_total,vga.horiz_total); $display("%0s: VGA rows/frame=%0d | TV line=%0d clk (%0.2f kHz) lines/frame=%0d picture lines=%0d frame=%0.2f Hz convert=%0d ilace=%0d",
		name, c_frame, t_hs_per, 90000.0/t_hs_per, t_frame, t_de_lines, 90000000.0/t_vs_per, tv.convert, tv_ilace); stats();
end
endtask

task wait_frames(input integer n); integer k; begin for (k=0;k<n;k=k+1) @(posedge t_vs); end endtask

integer nzr=0; always @(posedge clk) if (r!=0) nzr<=nzr+1;
integer k, line_no, px; reg [0:63] bmp [0:47]; reg cap=0; reg t_de_q=0; reg t_vs_q2=0;
always @(posedge clk) begin
	t_de_q <= t_de; t_vs_q2 <= t_vs;
	if (cap) begin
		if (t_vs & ~t_vs_q2) begin line_no = -1; end
		if (t_de & ~t_de_q) begin line_no = line_no + 1; px = 0; end
		if (t_de && ce) begin if (line_no>=0 && line_no<48 && px/2 < 64) bmp[line_no][px/2] = (tr != 0); px = px + 1; end
	end
end
task dump(input [255:0] name); integer a,b; begin
	$display("TAG %0s", name);
	for (a=0;a<40;a=a+1) begin for (b=0;b<60;b=b+1) $write("%s", bmp[a][b] ? "#" : "."); $write("\n"); end
end endtask
initial begin
	for (k=0;k<65536;k=k+1) begin vga.plane_ram_0.mem[k]=8'h41 + (k%3); vga.plane_ram_1.mem[k]=8'h07; end
	$readmemh("sim/crt15k/font16.hex", font16);
	for (k=0;k<4096;k=k+1) vga.plane_ram_2.mem[(k/16)*32 + (k%16)] = font16[k];   // font map 0: 32 bytes per character
	for (k=0;k<16;k=k+1) vga.internal_palette_ram.mem[k]=k;
	vga.dac_ram.mem[7]=18'h3FFFF;
	repeat(20) @(posedge clk); rst_n = 1;
	iow(1,2,8'h67);
	seq(0,8'h03); seq(1,8'h00); seq(2,8'h03); seq(3,8'h00); seq(4,8'h02);
	crtc(8'h11,8'h0E);
	crtc(0,8'h5F); crtc(1,8'h4F); crtc(2,8'h50); crtc(3,8'h82); crtc(4,8'h55); crtc(5,8'h81);
	crtc(6,8'hBF); crtc(7,8'h1F); crtc(8,8'h00); crtc(9,8'h4F); crtc(10,8'h20); crtc(11,8'h00);
	crtc(8'h10,8'h9C); crtc(8'h11,8'h8E); crtc(8'h12,8'h8F); crtc(8'h13,8'h28); crtc(8'h14,8'h1F); crtc(8'h15,8'h96); crtc(8'h16,8'hB9); crtc(8'h17,8'hA3); crtc(8'h18,8'hFF);
	iow(1,4'hE,8'h05); iow(1,4'hF,8'h10); iow(1,4'hE,8'h06); iow(1,4'hF,8'h0E);
	iow(1,0,8'h10); iow(1,0,8'h0C); iow(1,0,8'h12); iow(1,0,8'h0F); iow(1,0,8'h27); iow(1,0,8'h07);
	vstretch = 1; ilace_en = 1;   // Interlace selected: 8x8 text must still come out progressive
	wait_frames(6); report("mode03h 8x8, Interlace selected");
	 cap=1; wait_frames(2); cap=0; dump("output, top-left (8x8 font):");
	text8 = 0; squeeze = 1; wait_frames(4); cap=1; wait_frames(2); cap=0; dump("output, top-left (Squeezed: loaded 8x16 font, row pairs OR-ed):");
	squeeze = 0; ilace_en = 0; wait_frames(4); cap=1; wait_frames(2); cap=0; dump("output, top-left (VGA 9x16, line drop):");
	$finish;
end
initial begin #2000000000; $display("TIMEOUT"); $finish; end
endmodule
