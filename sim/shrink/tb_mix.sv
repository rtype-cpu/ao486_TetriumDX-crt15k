// Old against new: the mix's DC filter and Audio Boost, left and right sharing one circuit; the scaler's picture size (SVGA and measured)
module tb;
  reg clk = 0; always #5 clk = ~clk; reg ce = 0, mode = 0; reg [18:0] l = 0, r = 0; wire [15:0] d0l, d0r, d1l, d1r, c0l, c0r, c1l, c1r; integer n, k, err = 0, verr = 0, nv = 0;
  mix_dc_block_old a0 (clk, ce, l, d0l); mix_dc_block_old a1 (clk, ce, r, d0r); mix_dc_block b (clk, ce, l, r, d1l, d1r);
  acompr_old e0 (clk, mode, d0l, c0l); acompr_old e1 (clk, mode, d0r, c0r); acompr f (clk, mode, d1l, d1r, c1l, c1r);
  reg en = 0, de = 0, vs = 0; reg [11:0] fw = 640, fh = 480, ax = 4, ay = 3, wd = 320, hg = 200, hw = 1920, hh = 1080, x = 0, y = 0; reg [2:0] sc = 0; wire [12:0] ox, oy, fx, fy, nx, ny;
  video_scale_int_old s (.CLK_VIDEO(clk), .HDMI_WIDTH(hw), .HDMI_HEIGHT(hh), .SCALE(sc), .hsize(fw), .vsize(fh), .arx_i(ax), .ary_i(ay), .arx_o(fx), .ary_o(fy));
  video_freak_old v0 (.CLK_VIDEO(clk), .CE_PIXEL(1'b1), .VGA_VS(vs), .HDMI_WIDTH(hw), .HDMI_HEIGHT(hh), .VGA_DE(), .VIDEO_ARX(ox), .VIDEO_ARY(oy), .VGA_DE_IN(de), .ARX(ax), .ARY(ay), .CROP_SIZE(12'd0), .CROP_OFF(5'd0), .SCALE(sc));
  video_freak     v1 (.CLK_VIDEO(clk), .CE_PIXEL(1'b1), .VGA_VS(vs), .HDMI_WIDTH(hw), .HDMI_HEIGHT(hh), .VGA_DE(), .VIDEO_ARX(nx), .VIDEO_ARY(ny), .VGA_DE_IN(de), .ARX(ax), .ARY(ay), .CROP_SIZE(12'd0), .CROP_OFF(5'd0), .SCALE(sc), .SET_SIZE(en), .SET_WIDTH(fw), .SET_HEIGHT(fh));
  always @(posedge clk) begin x <= x == wd + 20 ? 0 : x + 1; if (x == wd + 20) y <= y >= hg + 5 ? 0 : y + 1; de <= x < wd && y < hg; vs <= y == hg + 2; end
  initial begin
    for (n = 0; n < 40000; n = n + 1) begin if (n % 3000 == 0) mode = $urandom;
      @(posedge clk) ce <= 1; l <= (n / 500) % 2 ? $urandom : 19'(32'sd60000 - (n % 7) * 17000) + ($urandom & 4095); r <= (n / 700) % 2 ? $urandom : 19'(-(n % 5) * 9000) - ($urandom & 1023);
      @(posedge clk) ce <= 0; repeat (20) @(posedge clk); #1;
      if (d0l !== d1l || d0r !== d1r || c0l !== c1l || c0r !== c1r) begin err = err + 1; if (err < 5) $display("mix %0d: %h %h %h %h now %h %h %h %h", n, d0l, d0r, c0l, c0r, d1l, d1r, c1l, c1r); end end
    for (n = 0; n < 60; n = n + 1) begin sc = $urandom % 5; en = $urandom; ay = ($urandom & 3) ? 3 : 0; ax = ay ? 4 : $urandom & 1; fw = 320 * (1 + $urandom % 4); fh = 200 + 40 * ($urandom % 15); wd = 160 * (1 + $urandom % 4); hg = 100 + 50 * ($urandom % 4); hw = ($urandom & 1) ? 1920 : 1280; hh = hw == 1920 ? 1080 : 720;
      repeat (3 * (wd + 21) * (hg + 6) + 5000) @(posedge clk); nv = nv + 1;
      if ({nx, ny} !== (en ? {fx, fy} : {ox, oy})) begin verr = verr + 1; $display("size %0d: %h %h, now %h %h", n, en ? fx : ox, en ? fy : oy, nx, ny); end end
    $display("mix: 40000 samples, %0d different; %0d picture sizes, %0d different", err, nv, verr); $finish; end
endmodule
