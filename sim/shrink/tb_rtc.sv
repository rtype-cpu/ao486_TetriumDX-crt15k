// Clock chip, old against new: times set close to a roll-over, both counting modes, 12 and 24 hours, alarms, daylight saving
module tb;
  reg clk = 0; always #5 clk = ~clk; reg rst_n = 0, a = 0, rd = 0, wr = 0, mw = 0; reg [7:0] wd, ma, md, v0, v1; wire [7:0] q0, q1; wire i0, i1; integer n, i, err = 0, cmp = 0, irqs = 0, carry = 0, k; reg bin, h24; reg [7:0] set[0:9], cen, rb; reg [6:0] idx[0:11];
  rtc_old o (.clk, .rst_n, .irq(i0), .io_address(a), .io_read(rd), .io_readdata(q0), .io_write(wr), .io_writedata(wd), .bootcfg(6'h2d), .mgmt_address(ma), .mgmt_write(mw), .mgmt_writedata(md), .clock_rate(28'd16385));
  rtc     u (.clk, .rst_n, .irq(i1), .io_address(a), .io_read(rd), .io_readdata(q1), .io_write(wr), .io_writedata(wd), .bootcfg(6'h2d), .mgmt_address(ma), .mgmt_write(mw), .mgmt_writedata(md), .clock_rate(28'd16385));
  task out(input x, input [7:0] d); begin @(posedge clk) begin a <= x; wd <= d; wr <= 1; end @(posedge clk) wr <= 0; repeat (3) @(posedge clk); end endtask
  task in; begin @(posedge clk) begin a <= 1; rd <= 1; end @(posedge clk) rd <= 0; @(negedge clk) begin v0 = q0; v1 = q1; end repeat (2) @(posedge clk); end endtask
  task put(input [6:0] x, input [7:0] d); if ($urandom & 1) begin @(posedge clk) begin ma <= x; md <= d; mw <= 1; end @(posedge clk) mw <= 0; end else begin out(0, x); out(1, d); end endtask
  function [7:0] f(input integer x); f = bin ? x : {4'(x / 10), 4'(x % 10)}; endfunction
  function integer near(input integer lo, hi); near = ($urandom % 4) ? hi - ($urandom % 2) : lo + ($urandom % (hi - lo + 1)); endfunction
  function [7:0] hour(input integer x); hour = h24 ? f(x) : f(x % 12 + 1) | (x >= 12 ? 8'h80 : 8'h00); endfunction
  integer mo, dm, hr; localparam [11:0] SHORT = 12'b010100101000;
  initial begin repeat (5) @(posedge clk); rst_n = 1; put(7'h0a, 8'h26);
    for (n = 0; n < `ROUNDS; n = n + 1) begin bin = $urandom; h24 = $urandom; cen = f(near(0, 99));
      mo = ($urandom % 3) ? ($urandom % 12) + 1 : ($urandom & 1) ? 4 : 10; dm = mo == 2 ? 28 + ($urandom & 1) : SHORT[mo - 1] ? 30 : 31; hr = ($urandom % 3) ? near(0, 23) : ($urandom & 1) ? 0 : 1;
      put(7'h0b, 8'h80);                                                // stopped while it is set
      set[0] = f(near(0, 59)); set[2] = f(near(0, 59)); set[4] = hour(hr); set[6] = ($urandom & 1) ? 1 : 1 + ($urandom % 7); set[7] = f(near(1, dm)); set[8] = f(mo); set[9] = f(near(0, 99));
      set[1] = ($urandom & 1) ? 8'hff : f(near(0, 59)); set[3] = ($urandom & 1) ? 8'hc0 : f($urandom & 1 ? 0 : 59); set[5] = ($urandom & 1) ? 8'hff : hour($urandom & 1 ? hr : hr + 1);
      if (!bin && dm >= 30 && set[7] >= 8'h30) rb = 0; else rb = ($urandom & 1);                     // (daylight saving on a 30th or 31st: the old one misread it)
      for (i = 0; i < 10; i = i + 1) put(i, set[i]); put(($urandom & 1) ? 7'h37 : 7'h32, cen); put(7'h32, cen); put(7'h0b, {1'b0, 3'($urandom), 1'b0, bin, h24, rb[0]});
      repeat (2 + $urandom % 2) begin
        // the second passes: wait for "update in progress" to come and go
        out(0, 8'h0a); i = 0; while (!(v1[7] && i) && i < 20000) begin in; i = i + 1; end while (v1[7] || v0[7]) in; repeat (20) @(posedge clk);
        if (i0 != i1) err = err + 1; if (i0) irqs = irqs + 1;
        for (i = 0; i < 64; i = i + 1) if (i < 14 || i == 7'h32 || i == 7'h37 || n % 50 == 0) begin out(0, i); in; cmp = cmp + 1; if (i == 7 && v0 == 1) carry = carry + 1; if (v0 !== v1 && !(i == 12 && v0[6] !== v1[6])) begin err = err + 1; if (err < 10) $display("round %0d reg %h: %h, now %h (binary %b, 24 hours %b, dst %b; set %h:%h:%h dow %h day %h month %h)", n, i[7:0], v0, v1, bin, h24, rb[0], set[4], set[2], set[0], set[6], set[7], set[8]); end end
      end end
    $display("rtc: %0d registers compared, %0d different, %0d interrupts, %0d new months", cmp, err, irqs, carry); $finish; end
endmodule
