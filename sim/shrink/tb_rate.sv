// rate_ce against the sum it replaces: the same enables, a clock later
module tb;
  reg clk = 0; always #5 clk = ~clk; reg rs = 1; reg [27:0] inc = 800, rate = 1000; wire ce; reg [27:0] s = 0; reg o = 0, o1 = 0; integer r, err = 0, n = 0;
  rate_ce u (.clk(clk), .restart(rs), .inc(inc), .rate(rate), .ce(ce));
  always @(posedge clk) begin o1 <= o; if (rs) begin s = 0; o <= 0; end else begin s = s + inc; if (s >= rate) begin s = s - rate; o <= 1; end else o <= 0; end
    if (!rs && ce !== o) err <= err + 1; if (ce) n <= n + 1; end
  initial begin
    for (r = 0; r < 3000; r = r + 1) begin @(posedge clk); #1 rs = 1; rate = r & 1 ? 34615385 : $urandom_range(1, 1 << 27); inc = r % 7 == 0 ? rate : $urandom_range(1, rate); repeat (2) @(posedge clk); #1 rs = 0; repeat (500) @(posedge clk); end
    $display("rate_ce: %0d enables, %0d differences", n, err); $finish; end
endmodule
