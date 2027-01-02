// Two saa1099 (old) against saa1099_x2: the same random writes. The sums are compared on every clock against the
// old ones of the last 64 clocks (a write in the same round as an envelope's pulse can take that one pulse in or leave it
// out, and the envelope stays a step apart: about one write in some thousands, the only long runs); runs of clocks without a match within 1 (the old ones round each chip) are counted.
module tb;
  parameter integer NF3 = 1;      // 1: noise clocked by voices only (phases alike); 0: fixed rates, compared by counting
  reg clk = 0; always #5 clk = ~clk;
  reg rst_n = 0, ce = 0, wr = 0, chip = 0, a0 = 0; reg [7:0] din = 0; reg [27:0] sum = 0;
  wire [7:0] l0, r0, l1, r1; wire [8:0] nl, nr; wire [8:0] ol = l0 + l1, orr = r0 + r1;
  always @(posedge clk) begin if (sum + 7159090 >= 34615385) begin sum <= sum + 7159090 - 34615385; ce <= 1; end else begin sum <= sum + 7159090; ce <= 0; end end
  saa1099_old c0 (.clk_sys(clk), .ce(ce), .rst_n(rst_n), .cs_n(chip), .a0(a0), .wr_n(~wr), .din(din), .out_l(l0), .out_r(r0));
  saa1099_old c1 (.clk_sys(clk), .ce(ce), .rst_n(rst_n), .cs_n(~chip), .a0(a0), .wr_n(~wr), .din(din), .out_l(l1), .out_r(r1));
  saa1099_x2 n (.clk_sys(clk), .ce(ce), .rst_n(rst_n), .wr(wr), .chip(chip), .a0(a0), .din(din), .out_l(nl), .out_r(nr));
  reg [17:0] hist[64]; integer k, run = 0, worst = 0, bad = 0, tot = 0, r, j, change = 0, longest = 0; reg hit; reg chk = 0; reg [17:0] last = 0;
  reg [16:0] lo[4], ln[4]; integer so[4], sn[4]; initial for (j = 0; j < 4; j = j + 1) begin so[j] = 0; sn[j] = 0; lo[j] = 0; ln[j] = 0; end
  wire [16:0] wo[4]; assign wo[0] = c0.top.noise_gen.lfsr; assign wo[1] = c0.bottom.noise_gen.lfsr; assign wo[2] = c1.top.noise_gen.lfsr; assign wo[3] = c1.bottom.noise_gen.lfsr;
  always @(posedge clk) begin
    if (hist[63] != {ol, orr}) for (k = 63; k > 0; k = k - 1) hist[k] <= hist[k-1]; hist[0] <= {ol, orr};
    for (j = 0; j < 4; j = j + 1) begin if (wo[j] != lo[j]) so[j] <= so[j] + 1; lo[j] <= wo[j]; if (n.ram_lfsr.mem[j] != ln[j]) sn[j] <= sn[j] + 1; ln[j] <= n.ram_lfsr.mem[j]; end
    hit = hist[20][17:9] == nl && hist[20][8:0] == nr; if (!hit) for (k = 0; k < 64; k = k + 1) if (hist[k][17:9] - nl + 9'd1 <= 2 && hist[k][8:0] - nr + 9'd1 <= 2) hit = 1;
    if (chk) begin tot <= tot + 1; if ({nl, nr} != last) change <= change + 1; last <= {nl, nr};
      if (hit) run <= 0; else begin run <= run + 1; bad <= bad + 1; if (run > longest) longest <= run; end end else run <= 0;
  end
  task w(input c, input [4:0] r, input [7:0] d); begin
    @(posedge clk); #1 chip = c; a0 = 1; din = r; wr = 1; @(posedge clk); #1 wr = 0; repeat (50) @(posedge clk);
    #1 a0 = 0; din = d; wr = 1; @(posedge clk); #1 wr = 0; repeat (50) @(posedge clk); end endtask
  initial begin
    repeat (40) @(posedge clk); rst_n = 1;
    for (r = 0; r < `ROUNDS; r = r + 1) begin
      chk = 0;
      if (r % 10 == 0) for (j = 0; j < 2; j = j + 1) begin w(j, 'h1C, 2); for (k = 0; k < 6; k = k + 1) begin w(j, k, $urandom); w(j, 8 + k, $urandom); end w(j, 'h10, $urandom | 'h44); w(j, 'h11, $urandom | 'h44); w(j, 'h12, $urandom | 'h44);
        w(j, 'h14, $urandom); w(j, 'h15, $urandom & (r % 20 ? 63 : 0)); w(j, 'h16, NF3 ? 'h33 : $urandom); w(j, 'h18, $urandom & $urandom); w(j, 'h19, $urandom); w(j, 'h1C, 1); end
      repeat (12) begin j = $urandom_range(0, 31); if (j != 'h16 || !NF3) w($urandom, j, j == 'h1C ? 1 : $urandom); end
      repeat (200) @(posedge clk); chk = 1;
      repeat (`LEN) @(posedge clk);
    end
    $display("Game Blaster, %s: %0d clocks, output changed %0d times, no match on %0d clocks, longest %0d in a row", NF3 ? "noise from voices" : "fixed noise rates", tot, change, bad, longest);
    for (j = 0; j < 4; j = j + 1) $display("  noise %0d: steps old %0d, new %0d, %s", j, so[j], sn[j], (NF3 && wo[j] == n.ram_lfsr.mem[j]) ? "same state" : "");
    $finish;
  end
endmodule
