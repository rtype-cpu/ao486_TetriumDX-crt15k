// joystick, old against new: random modes, positions and buttons; port 201h polled as by games and compared at every read
module tb;
  reg clk = 0; always #5 clk = ~clk; reg rst_n = 0; reg [13:0] d1 = 0, d2 = 0; reg [15:0] a1 = 0, a2 = 0; reg [2:0] mode = 0; reg [1:0] timed = 0, dis = 0; reg rd = 0, wr = 0; wire [7:0] q0, q1;
  joystick_old o (.rst_n, .clk, .clock_rate(28'd34615385), .dig_1(d1), .dig_2(d2), .ana_1(a1), .ana_2(a2), .mode, .timed, .dis, .read(rd), .write(wr), .readdata(q0));
  joystick     n (.rst_n, .clk, .clock_rate(28'd34615385), .dig_1(d1), .dig_2(d2), .ana_1(a1), .ana_2(a2), .mode, .timed, .dis, .read(rd), .write(wr), .readdata(q1));
  integer r, k, gap, nr = 0, err = 0, near = 0, edges = 0; reg [7:0] v0, v1, h[24]; reg hit; reg [3:0] ax = 0; integer j;
  always @(posedge clk) begin for (j = 23; j > 0; j = j - 1) h[j] <= h[j-1]; h[0] <= q0; end
  initial begin repeat (20) @(posedge clk); #1 rst_n = 1; n.rate_grav.acc = 29'(-34615385);   // (the 20 kHz clock runs in reset too: start both alike)
    for (r = 0; r < 600; r = r + 1) begin
      #1 mode = r % 6; timed = r / 6; dis = r % 5 == 4 ? $urandom : 0; d1 = $urandom & $urandom; d2 = $urandom & $urandom; a1 = r & 8 ? 0 : $urandom; a2 = r & 16 ? 0 : $urandom;
      repeat (5) @(posedge clk); #1 wr = 1; @(posedge clk); #1 wr = 0; repeat (4) @(posedge clk);
      gap = timed == 0 ? 100 : 7; for (k = 0; k < 420; k = k + 1) begin
        #1 rd = 1; @(posedge clk); #1 rd = 0; v0 = q0; v1 = q1; nr = nr + 1; if (v0[3:0] != ax) edges = edges + 1; ax = v0[3:0];
        if (v0 !== v1) begin hit = 0; for (j = 0; j < 24; j = j + 1) if (h[j] === v1) hit = 1; if (hit && (timed == 0 || mode == 2)) near = near + 1; else begin err = err + 1; if (err < 10) $display("round %0d mode %0d timed %0d read %0d: old %b new %b", r, mode, timed, k, v0, v1); end end
        repeat (gap - 1) @(posedge clk); end end
    $display("joystick: %0d reads, %0d with an axis changed, %0d differ by under 24 clocks in timed or Gravis mode, %0d errors", nr, edges, near, err); $finish; end
endmodule
