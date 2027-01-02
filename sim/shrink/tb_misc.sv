// Old against new: alsa (Linux audio: buffer messages over SPI, samples out of memory) and video_calc (what the host reads of a picture)
module tb;
  reg clk = 0; always #20 clk = ~clk; reg reset = 1, ss = 1, sck = 0, mosi = 0; integer err = 0, i, r, k, n0 = 0, n1 = 0, cmp = 0;
  wire [31:3] a0, a1; wire q0, q1, m0, m1; wire [15:0] l0, r0, l1, r1; reg [63:0] d0, d1; reg y0 = 0, y1 = 0, p0 = 0, p1 = 0; reg [31:0] s0[65536], s1[65536]; reg [31:0] last0 = 0, last1 = 0;
  alsa_old o (.reset, .clk, .ram_address(a0), .ram_data(d0), .ram_req(q0), .ram_ready(y0), .spi_ss(ss), .spi_sck(sck), .spi_mosi(mosi), .spi_miso(m0), .pcm_l(l0), .pcm_r(r0));
  alsa     n (.reset, .clk, .ram_address(a1), .ram_data(d1), .ram_req(q1), .ram_ready(y1), .spi_ss(ss), .spi_sck(sck), .spi_mosi(mosi), .spi_miso(m1), .pcm_l(l1), .pcm_r(r1));
  function [63:0] mem(input [28:0] a); mem = {~a[15:0], a[15:0] ^ 16'h5a5a, a[15:0] + 16'h77, a[15:0]}; endfunction
  always @(posedge clk) begin p0 <= q0; y0 <= p0 ^ q0; d0 <= mem(a0); p1 <= q1; y1 <= p1 ^ q1; d1 <= mem(a1);
    if ({l0, r0} != last0) begin s0[n0] = {l0, r0}; n0 = n0 + 1; last0 = {l0, r0}; end if ({l1, r1} != last1) begin s1[n1] = {l1, r1}; n1 = n1 + 1; last1 = {l1, r1}; end end
  task msg(input [18:3] wptr, input [18:3] len, input [31:3] addr); reg [127:0] m; begin m = 0; m[82:67] = wptr; m[50:35] = len; m[31:3] = addr; ss = 0; #100;
    for (i = 0; i < 128; i = i + 1) begin mosi = m[{i[6:3], ~i[2:0]}]; #37 sck = 1; #37 sck = 0; end #100 ss = 1; #2000; end endtask
  // video
  reg cv = 0, c1 = 0, cs = 0; always #5.55 cv = ~cv; always #5 c1 = ~c1; always #14 cs = ~cs; reg ce = 0, de = 0, hs = 0, vs = 0; reg [4:0] par = 0; wire [15:0] v0, v1; integer x = 0, y = 0, ht = 800, vt = 449, wd = 640, hg = 400, dv = 3, c = 0;
  video_calc_old vo (.clk_100(c1), .clk_vid(cv), .clk_sys(cs), .ce_pix(ce), .de, .hs, .vs, .vs_hdmi(vs), .f1(1'b0), .new_vmode(1'b0), .video_rotated(1'b0), .par_num(par), .dout(v0));
  video_calc     vn (.clk_100(c1), .clk_vid(cv), .clk_sys(cs), .ce_pix(ce), .de, .hs, .vs, .vs_hdmi(vs), .f1(1'b0), .new_vmode(1'b0), .video_rotated(1'b0), .par_num(par), .dout(v1));
  always @(posedge cv) begin c <= c == dv ? 0 : c + 1; ce <= c == 0; if (ce) begin x <= x >= ht - 1 ? 0 : x + 1; if (x >= ht - 1) y <= y >= vt - 1 ? 0 : y + 1; de <= x < wd && y < hg; hs <= x >= wd + 16 && x < wd + 80; vs <= y >= hg + 10 && y < hg + 12; end end
  always @(posedge cs) begin par <= par == 18 ? 0 : par + 1; if (v0 !== v1 && !reset) err = err + 1; if (!reset) cmp = cmp + 1; end
  initial begin repeat (30) @(posedge clk); reset = 0;
    for (r = 0; r < 60; r = r + 1) begin case (r / 20) 0: begin ht = 800; vt = 449; wd = 640; hg = 400; dv = 3; end 1: begin ht = 400; vt = 262; wd = 320; hg = 240; dv = 7; end default: begin ht = 1056; vt = 628; wd = 800; hg = 600; dv = 2; end endcase
      msg((r * 37) % 512, 512, 29'h123000); repeat (20000) @(posedge clk); end
    k = 0; for (i = 0; i < n0 && i < n1; i = i + 1) if (s0[i] !== s1[i]) k = k + 1;
    $display("alsa: %0d / %0d samples, %0d different; video_calc: %0d reads, %0d different (lines %0d, height %0d)", n0, n1, k, cmp, err, vn.vid_hcnt, vn.vid_vcnt); $finish; end
endmodule
