// audio_out, old against new: the same samples must come out of the mixer, in the same order (the new one is ahead)
module tb;
  reg clk = 0; always #5 clk = ~clk; reg reset = 1; reg [4:0] att = 0; reg [1:0] boost = 0, mix = 0; reg [15:0] l = 0, r = 0, al = 0, ar = 0; parameter [0:0] SR = 0;
  reg [7:0] c0 = 3, c1 = 3, c2 = 1;
  `define P .reset, .clk, .sample_rate(SR), .flt_rate(7056000), .cx(40'd4258969), .cx0(c0), .cx1(c1), .cx2(c2), .cy0(-24'd6216759), .cy1(24'd6143386), .cy2(-24'd2023767), \
     .att, .boost, .mix, .is_signed(1'b1), .core_l(l), .core_r(r), .alsa_l(al), .alsa_r(ar)
  wire [2:0] bo, bn, lo, ln, so, sn, po, pn;
  audio_out_old o (`P, .i2s_bclk(bo[0]), .i2s_lrclk(bo[1]), .i2s_data(bo[2]), .spdif(so[0]), .dac_l(), .dac_r());
  audio_out     n (`P, .i2s_bclk(bn[0]), .i2s_lrclk(bn[1]), .i2s_data(bn[2]), .spdif(sn[0]), .dac_l(), .dac_r());
  reg [31:0] ho[16]; integer k, i, lag[16], tot = 0, t = 0, amp, best, iir = 0, worst = 0, d, mc = 0, sdiff = 0, maxl = 0, li = -1; real ph = 0;
  initial for (k = 0; k < 16; k = k + 1) lag[k] = 0;
  initial n.flt_acc = 33'(-24576000);
  reg skip = 1; reg [31:0] hn[16]; reg [31:0] prev = 0; integer moved = 0;
  always @(negedge clk) begin
    if (o.mclk_ce !== n.mclk_ce && t > 1000) mc = mc + 1;
    if (o.sample_ce) begin
      for (k = 15; k > 0; k = k - 1) hn[k] = hn[k-1]; hn[0] = {n.al, n.ar};
      if (!skip) begin tot = tot + 1; if ({o.al, o.ar} != prev) moved = moved + 1; for (k = 0; k < 16; k = k + 1) if (hn[k] === {o.al, o.ar}) lag[k] = lag[k] + 1;
        d = $signed(o.acl) - $signed(n.acl); if (d < 0) d = -d; if (d > worst) worst = d; if (d != 0) iir = iir + 1; end
      prev = {o.al, o.ar};
    end
    t = t + 1; if (t % 97 == 0) begin ph = ph + 0.01 + (t % 1000000) * 3.0e-8; l = amp * $sin(ph); r = amp * $cos(ph * 1.7) + 2000; if (i != li) begin li = i; al = $urandom; ar = $urandom; al = $signed(al) >>> 3; ar = $signed(ar) >>> 3; end end
  end
  initial begin amp = 20000; repeat (100) @(posedge clk); reset = 0; repeat (`WARM) @(posedge clk);
    for (i = 0; i < 24; i = i + 1) begin skip = 1; boost = i[1:0]; mix = i[3:2]; att = i < 16 ? 0 : i == 23 ? 16 : i - 15; amp = i[0] ? 30000 : 9000; repeat (512 * 24) @(posedge clk); skip = 0; repeat (512 * 100) @(posedge clk);
      best = 0; for (k = 0; k < 16; k = k + 1) begin if (lag[k] > lag[best]) best = k; end sdiff = sdiff + lag[best]; if (best > maxl) maxl = best; for (k = 0; k < 16; k = k + 1) lag[k] = 0; end
    $display("audio_out at %0d kHz: %0d samples (%0d of them changes), %0d the same, up to %0d samples earlier; filter output differs in %0d, by %0d at most; bit clock differs in %0d", SR ? 96 : 48, tot, moved, sdiff, maxl, iir, worst, mc); $finish; end
endmodule
