// Old DMA controller against the new one: same port writes and device requests, each with its own memory.
// Compared per channel: memory transfers (address, width, direction, data), data and terminal counts handed
// to the devices, and everything the CPU reads back.
module dev #(parameter N = 0) (input clk, input rst_n, input [4:0] a, input rd, wr, input [7:0] wd, output [7:0] q, input m, s, p,
           input [7:0] want, output reg [7:0] got_tc, output idle, output [7:0] acks);
  reg [15:0] need[8]; wire [7:0] req, ack, tc; wire [15:0] rdat[8]; wire [7:0] r8[4];
  wire [23:0] ma; wire m16, mr, mw; wire [15:0] mwd; reg wait_n = 0, dv = 0; reg [15:0] md; reg [5:0] q0 = 0; integer quiet = 0;
  integer seed = 77 + N; reg [2:0] st = 0; reg [3:0] d = 0;
  genvar i;
  generate for (i = 0; i < 8; i = i + 1) assign req[i] = need[i] != 0 && !ack[i]; endgenerate
  assign rdat[0] = r8[0]; assign rdat[1] = r8[1]; assign rdat[2] = r8[2]; assign rdat[3] = r8[3]; assign rdat[4] = 0; assign ack[4] = 0; assign tc[4] = 0;
  // log: per channel a running hash
  reg [31:0] h[8]; reg [7:0] cnt[8]; reg [15:0] wv[8];
  `DUT #() u (.clk(clk), .rst_n(rst_n), .io_address(a), .io_read(rd), .io_readdata(q), .io_write(wr), .io_writedata(wd), .io_master_cs(m), .io_slave_cs(s), .io_page_cs(p),
    .mem_address(ma), .mem_16bit(m16), .mem_waitrequest(!wait_n), .mem_read(mr), .mem_readdatavalid(dv), .mem_readdata(md), .mem_write(mw), .mem_writedata(mwd),
    .dma_0_req(req[0]), .dma_0_ack(ack[0]), .dma_0_tc(tc[0]), .dma_0_readdata(r8[0]), .dma_0_writedata(wv[0][7:0]),
    .dma_1_req(req[1]), .dma_1_ack(ack[1]), .dma_1_tc(tc[1]), .dma_1_readdata(r8[1]), .dma_1_writedata(wv[1][7:0]),
    .dma_2_req(req[2]), .dma_2_ack(ack[2]), .dma_2_tc(tc[2]), .dma_2_readdata(r8[2]), .dma_2_writedata(wv[2][7:0]),
    .dma_3_req(req[3]), .dma_3_ack(ack[3]), .dma_3_tc(tc[3]), .dma_3_readdata(r8[3]), .dma_3_writedata(wv[3][7:0]),
    .dma_5_req(req[5]), .dma_5_ack(ack[5]), .dma_5_tc(tc[5]), .dma_5_readdata(rdat[5]), .dma_5_writedata(wv[5]),
    .dma_6_req(req[6]), .dma_6_ack(ack[6]), .dma_6_tc(tc[6]), .dma_6_readdata(rdat[6]), .dma_6_writedata(wv[6]),
    .dma_7_req(req[7]), .dma_7_ack(ack[7]), .dma_7_tc(tc[7]), .dma_7_readdata(rdat[7]), .dma_7_writedata(wv[7]));
  reg [31:0] mh = 0; integer k; reg rdd = 0;
  assign idle = quiet > 60; assign acks = ack;
  function [31:0] mix(input [31:0] x, input [31:0] y); mix = {x[26:0], x[31:27]} * 32'h9E3779B1 ^ y; endfunction
  always @(posedge clk) begin
    wait_n <= 0; dv <= 0;
    case (st)
      0: if (mr || mw) begin d <= $urandom; st <= 1; mh <= {5'd0, m16, mr, mw, ma} ^ (mw ? {mwd, 16'd0} : 0); end
      1: if (d != 0) d <= d - 1; else begin wait_n <= 1; rdd <= mr; st <= 2; d <= $urandom; end
      2: st <= rdd ? 3 : 4;
      3: if (d[2:0] != 0) d <= d - 1; else begin dv <= 1; md <= ma[15:0] * 16'h1357 ^ ma[23:8]; st <= 4; end
      4: st <= 5; 5: st <= 0;
    endcase
    quiet <= (mr || mw || |ack || |tc || st != 0) ? 0 : quiet + 1;
    for (k = 0; k < 8; k = k + 1) begin
      if (!rst_n) begin need[k] <= 0; h[k] <= 0; cnt[k] <= 0; wv[k] <= k; end
      else begin
        need[k] <= need[k] + (want[k] ? 8'd9 : 8'd0) - (ack[k] && need[k] != 0 ? 8'd1 : 8'd0); if (want[k]) quiet <= 0;
        if (ack[k]) begin mh <= 0; rdd <= 0; cnt[k] <= cnt[k] + 1; wv[k] <= wv[k] * 16'h6255 + 16'h3619; h[k] <= mix(mix(h[k], mh), rdd ? rdat[k] : 0); end
        if (tc[k]) h[k] <= mix(h[k], {24'hC0FFEE, cnt[k]});
      end
    end
  end
endmodule
module tb;
  reg clk = 0; always #5 clk = ~clk;
  reg rst_n = 0; reg [4:0] a = 0; reg rd = 0, wr = 0, m = 0, s = 0, p = 0; reg [7:0] wd = 0, want = 0; wire [7:0] q0, q1; wire i0, i1;
  `undef DUT
  `define DUT dma
  dev_new n (.clk, .rst_n, .a, .rd, .wr, .wd, .q(q1), .m, .s, .p, .want, .got_tc(), .idle(i1), .acks());
  dev_old o (.clk, .rst_n, .a, .rd, .wr, .wd, .q(q0), .m, .s, .p, .want, .got_tc(), .idle(i0), .acks());
  integer err = 0, nr = 0, nt = 0, r, j, seed = 1, t; reg [7:0] v0, v1;
  task io(input w, input [2:0] cs, input [4:0] ad, input [7:0] d);   // as iobus.v: strobe, a clock, sample
    @(posedge clk); #1 {m, s, p} = cs; a = ad; wd = d;
    @(posedge clk); #1 rd = !w; wr = w;
    @(posedge clk); #1 rd = 0; wr = 0; v0 = q0; v1 = q1;
    @(posedge clk); #1 {m, s, p} = 0;
  endtask
  task chk(input [2:0] cs, input [4:0] ad); io(0, cs, ad, 0); nr = nr + 1;
    if (v0 !== v1) begin err = err + 1; if (err < 20) $display("read %b %h: old %h new %h round %0d", cs, ad, v0, v1, r); end endtask
  task prog(input [2:0] c);
    io(1, c[2] ? 4 : 2, c[2] ? 24 : 12, 0);
    for (j = 0; j < 2; j = j + 1) io(1, c[2] ? 4 : 2, c[2] ? {2'b0, c[1:0], 1'b0} << 1 : {2'b0, c[1:0], 1'b0}, $urandom);
    io(1, c[2] ? 4 : 2, c[2] ? {2'b0, c[1:0], 1'b1} << 1 : {2'b0, c[1:0], 1'b1}, $urandom_range(0, 11)); io(1, c[2] ? 4 : 2, c[2] ? {2'b0, c[1:0], 1'b1} << 1 : {2'b0, c[1:0], 1'b1}, ($urandom & 15) == 0);
    io(1, c[2] ? 4 : 2, c[2] ? 22 : 11, {$urandom & 6'h3f, c[1:0]});
    case (c) 0: io(1, 1, 7, $urandom); 1: io(1, 1, 3, $urandom); 2: io(1, 1, 1, $urandom); 3: io(1, 1, 2, $urandom);
             5: io(1, 1, 11, $urandom); 6: io(1, 1, 9, $urandom); default: io(1, 1, 10, $urandom); endcase
  endtask
  task readall; begin
    io(1, 2, 12, 0); io(1, 4, 24, 0);
    for (j = 0; j < 8; j = j + 1) begin chk(2, j); chk(2, j); chk(4, j << 1); chk(4, j << 1); end
    chk(2, 15); chk(4, 30); for (j = 0; j < 16; j = j + 1) chk(1, j);
  end endtask
  initial begin
    repeat (40) @(posedge clk); rst_n = 1; readall;
    for (r = 0; r < `ROUNDS; r = r + 1) begin
      io(1, 2, 15, 15); io(1, 4, 30, 15); repeat (70) @(posedge clk);      // (all masked, nothing under way: what follows does not race)
      for (t = 0; t < 8; t = t + 1) if (t != 4 && ($urandom & 1)) prog(t);
      case ($urandom & 15) 0: io(1, 4, 16, 4); 1: io(1, 2, 8, 4); 2: io(1, 2, 13, 0); 3: io(1, 4, 26, 0); 4: io(1, 4, 20, 4); default: begin io(1, 2, 8, 0); io(1, 4, 16, 0); end endcase
      if ($urandom & 7) begin io(1, 2, 14, 0); io(1, 4, 28, 0); end else io(1, 2, 15, $urandom);
      // a request by software lasts one clock in both: it is lost while another channel is served, so those rounds have no devices
      t = $urandom & 3; if (t == 0) for (j = 0; j < 8; j = j + 1) begin o.need[j] = 0; n.need[j] = 0; end
      if (t == 0) begin repeat (70) @(posedge clk); io(1, 2, 9, $urandom & 7); end else begin
      @(posedge clk); #1 want = $urandom & $urandom & 8'hEF; @(posedge clk); #1 want = 0;
      end
      // port accesses while the transfers run (registers the transfers do not change)
      for (t = 0; t < 120; t = t + 1) case ($urandom & 3) 0: chk(1, t & 15); 1: io(1, 1, 4, t); 2: chk(2, 13); default: repeat ($urandom & 7) @(posedge clk); endcase
      t = 0; while (!(i0 && i1) && t < 60000) begin @(posedge clk); t = t + 1; end
      readall; chk(2, 8); chk(4, 16);
      for (j = 0; j < 8; j = j + 1) begin nt = nt + n.cnt[j];
        if (n.h[j] !== o.h[j] || n.cnt[j] !== o.cnt[j]) begin err = err + 1; if (err < 20) $display("channel %0d: old %h %0d new %h %0d round %0d", j, o.h[j], o.cnt[j], n.h[j], n.cnt[j], r); end end
    end
    $display("DMA: %0d rounds, %0d reads compared, last transfer counts %0d: %0d differences", r, nr, nt, err); $finish;
  end
endmodule
