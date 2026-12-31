// SPDX-License-Identifier: GPL-3.0-or-later
//
// Quake drawing unit (quake_draw.sv) and geometry unit (quake_geo.sv) on the TetriumDX memory path:
// they share the DDR3 port with the CPU (between ram_direct and the DDR3). The CPU's L1 caches are
// write-through, so the units always read current data from the DDR3. A line that a unit has
// written is dropped from L1 (snoop), but only if the CPU has read it since the last time: such a
// snoop costs the CPU all ways of the cache set.
//
// CPU side: memory writes to physical 1CD0D080h..1CD0D0BFh: registers 0..7 (quake_draw.sv), 8..15
// (quake_geo.sv). ram_direct drops them (above the RAM). I/O port D0D4h is decoded in system.v:
//   read 5Ch = present and idle, bit 0 = drawing, bit 1 = geometry unit busy; write bit 0 = enable
// Units' writes to A0000h..AFFFFh go to the VGA memory (mode 13h: chained), 32 bits at a time.
//
// clk is the CPU / DDR3 clock, sys_ce is high in the clk cycles that end with a VGA clock edge.
module quake_port (
    input  logic        clk,
    input  logic        sys_ce,
    input  logic        reset,
    input  logic        en,
    output logic        d_busy,         // drawing unit
    output logic        g_busy,         // geometry unit

    // the CPU's requests as ram_direct takes them
    input  logic        cpu_we,
    input  logic        cpu_fill,       // a line fill ...
    input  logic [4:0]  cpu_n,          // ... of so many words
    input  logic        cpu_slow,       // the CPU clock is divided
    input  logic [28:0] cpu_addr,       // 64-bit words
    input  logic [7:0]  cpu_be,
    input  logic [63:0] cpu_data,

    // ram_direct's DDR3 side
    input  logic        c_rd,
    input  logic        c_we,
    input  logic [24:0] c_addr,
    input  logic [7:0]  c_burst,
    input  logic [63:0] c_din,
    input  logic [7:0]  c_be,
    output logic        c_busy,
    output logic        c_valid,

    // DDR3
    output logic        m_rd,
    output logic        m_we,
    output logic [24:0] m_addr,
    output logic [7:0]  m_burst,
    output logic [63:0] m_din,
    output logic [7:0]  m_be,
    input  logic        m_busy,
    input  logic        m_valid,
    input  logic [63:0] m_data,

    // L1 lines to drop
    output logic        snp_v,
    output logic [27:7] snp_a,
    input  logic        snp_rdy,

    // VGA plane memory: one address, a byte per plane
    output logic        vga_we,
    output logic [15:0] vga_addr,
    output logic [31:0] vga_data,
    output logic [3:0]  vga_mask,
    input  logic        vga_ready
);
  localparam logic [28:3] WIN = 26'(32'h1CD0_D080 >> 6);

  // ------------------------------------------------------------------ registers
  logic        r_v;
  logic [3:0]  r_a;
  logic [31:0] r_d;
  wire         r_hi = (cpu_be[3:0] == 4'd0);
  always_ff @(posedge clk) begin
    r_v <= en && cpu_we && !reset && (cpu_addr[28:3] == WIN);
    r_a <= {cpu_addr[2:0], r_hi};
    r_d <= r_hi ? cpu_data[63:32] : cpu_data[31:0];
  end

  // ------------------------------------------------------------------ the two units
  logic        dq_busy, gq_busy;
  logic        d_req, d_we, d_ack, g_req, g_we, g_ack, d_val, g_val;
  logic        m_v, m_rdy;
  logic [3:0]  m_a;
  logic [31:0] m_d;
  logic [24:0] d_addr, g_addr;
  logic [7:0]  d_burst, d_be, g_be;
  logic [3:0]  g_burst;
  logic [63:0] d_din, g_din, u_data;

  quake_geo u_geo (
      .clk, .reset, .en,
      .reg_we(r_v && r_a[3]), .reg_a(r_a[2:0]), .reg_d(r_d), .busy(gq_busy),
      .m_v, .m_a, .m_d, .m_rdy, .d_busy(dq_busy),
      .u_req(g_req), .u_we(g_we), .u_st(), .u_addr(g_addr), .u_burst(g_burst), .u_din(g_din), .u_be(g_be),
      .u_ack(g_ack), .u_valid(g_val), .u_data);

  quake_draw u_draw (
      .clk, .reset, .en,
      .cpu_we(r_v && !r_a[3]), .cpu_addr({23'(32'h000C_D080 >> 9), 3'd2, r_a[3:1]}),
      .cpu_be(r_a[0] ? 8'hF0 : 8'h0F), .cpu_data({2{r_d}}), .busy(dq_busy),
      .m_v, .m_a, .m_d, .m_rdy,
      .u_req(d_req), .u_we(d_we), .u_addr(d_addr), .u_burst(d_burst), .u_din(d_din), .u_be(d_be), .u_more(),
      .u_ack(d_ack), .u_valid(d_val), .u_data,
      .snp_v(), .snp_a(), .snp_rdy(1'b1));

  // ------------------------------------------------------------------ requests: two places, geometry unit first
  typedef struct packed {
    logic own; logic we; logic vga; logic [24:0] a; logic [7:0] n; logic [63:0] d; logic [7:0] be;
  } rq_t;
  rq_t         q0, q1, rin;
  logic        q0_v, q1_v, q_pop;
  wire         q_rdy = !q1_v;
  assign g_ack = g_req && q_rdy;
  assign d_ack = d_req && !g_req && q_rdy;
  always_comb begin
    rin = g_req ? {1'b1, g_we, 1'b0, g_addr, 4'd0, g_burst, g_din, g_be} : {1'b0, d_we, 1'b0, d_addr, d_burst, d_din, d_be};
    rin.vga = rin.we && (rin.a[24:13] == 12'h00A);
  end
  wire         q_push = (g_req || d_req) && q_rdy;
  always_ff @(posedge clk) begin
    if (q_pop || !q0_v) begin
      q0   <= q1_v ? q1 : rin;
      q0_v <= q1_v || q_push;
      q1_v <= 1'b0;
    end else if (q_push) begin
      q1   <= rin;
      q1_v <= 1'b1;
    end
    if (reset) begin q0_v <= 1'b0; q1_v <= 1'b0; end
  end

  // ------------------------------------------------------------------ DDR3 port: the CPU first
  // own: whose read data comes next, {unit, geometry unit, words}
  logic        gnt, sn_full;
  (* ramstyle = "logic" *) logic [6:0] own [0:15];
  logic [3:0]  wp, rp;
  logic [4:0]  n;
  // The DDR3 controller takes many reads before it is busy, the drawing unit alone can have about 20 on
  // their way (texture lines, depth words, commands), and this list and the drawing unit's own have 16
  // places: no more reads of the units from ten on (one more may pass, two wait in q0 / q1).
  wire  [3:0]  o_n = wp - rp;
  wire         o_full = (o_n >= 4'd10);
  wire  [6:0]  o = own[rp];
  wire         last = m_valid && (n + 5'd1 == o[4:0]);
  wire         want = q0_v && !q0.vga && !(q0.we ? sn_full : o_full);
  wire         want1 = q1_v && !q1.vga && !(q1.we ? sn_full : o_full);
  wire         m_take = gnt && !m_busy;
  assign m_rd    = gnt ? !q0.we : c_rd;
  assign m_we    = gnt ? q0.we  : c_we;
  assign m_addr  = gnt ? q0.a   : c_addr;
  assign m_burst = gnt ? q0.n   : c_burst;
  assign m_din   = gnt ? q0.d   : c_din;
  assign m_be    = gnt ? q0.be  : c_be;
  assign c_busy  = gnt || m_busy;
  assign c_valid = m_valid && !o[6];
  logic        v_free;
  assign q_pop   = m_take || (q0_v && q0.vga && v_free);
  always_ff @(posedge clk) begin
    if (gnt && m_busy) gnt <= 1'b1;
    else               gnt <= (gnt ? want1 : want) && !c_rd && !c_we;
    if (m_rd && !m_busy) begin
      own[wp] <= {gnt, q0.own, m_burst[4:0]};
      wp      <= wp + 4'd1;
    end
    if (m_valid) n <= last ? 5'd0 : n + 5'd1;
    if (last) rp <= rp + 4'd1;
    d_val  <= m_valid && o[6] && !o[5];
    g_val  <= m_valid && o[6] && o[5];
    u_data <= m_data;
    if (reset) begin gnt <= 1'b0; wp <= '0; rp <= '0; n <= '0; d_val <= 1'b0; g_val <= 1'b0; end
  end

  // ------------------------------------------------------------------ L1 lines to drop
  // seen: may the line be in L1? Set by the CPU's fills, cleared by a snoop; 1 MB, lines further apart
  // share a bit. They also share the D-cache set, and a snoop empties the whole set, so clearing the bit
  // is right for all of them, except for a line whose fill is still running: no clear then (a bit too
  // many only costs a snoop). A set and a clear in the same clock: the set.
  (* ramstyle = "M10K, no_rw_check" *) logic seen [0:8191];
  initial for (int i = 0; i < 8192; i++) seen[i] = 1'b0;
  logic        s1_v, s2_v, s2_seen;
  logic [27:7] s1_a, s2_a;
  (* ramstyle = "MLAB, no_rw_check" *) logic [27:7] sf [0:15];
  logic [3:0]  sf_wp, sf_rp;
  wire  [3:0]  sf_n = sf_wp - sf_rp;
  wire         fill  = cpu_fill && !reset;
  wire         s_hit = s2_v && s2_seen;
  logic        f_run;                   // a fill is running, or its tag may not be written yet
  logic [4:0]  f_n;                     // beats to come
  logic [3:0]  f_t;
  wire         clr = s_hit && !f_run && !cpu_slow;
  always_ff @(posedge clk) begin
    if (fill) begin
      f_run <= 1'b1;
      f_n   <= cpu_n;
      f_t   <= 4'd0;
    end else if (f_n != 5'd0) begin
      if (c_valid) f_n <= f_n - 5'd1;
    end else begin
      f_t <= f_t + 4'd1;
      if (f_t == 4'd9) f_run <= 1'b0;
    end
    if (reset) begin f_run <= 1'b0; f_n <= 5'd0; end
  end
  always_ff @(posedge clk) begin
    if (fill || clr) seen[fill ? cpu_addr[16:4] : s2_a[19:7]] <= fill;
    s1_v    <= m_take && q0.we;
    s1_a    <= q0.a[24:4];
    s2_v    <= s1_v;
    s2_a    <= s1_a;
    s2_seen <= seen[s1_a[19:7]];
    if (s_hit) begin sf[sf_wp] <= s2_a; sf_wp <= sf_wp + 4'd1; end
    if (snp_v && snp_rdy) sf_rp <= sf_rp + 4'd1;
    sn_full <= sf_n[3];                         // (up to five more are on their way)
    if (reset) begin s1_v <= 1'b0; s2_v <= 1'b0; sf_wp <= '0; sf_rp <= '0; sn_full <= 1'b0; end
  end
  assign snp_v = (sf_n != 4'd0);
  assign snp_a = sf[sf_rp];

  // ------------------------------------------------------------------ VGA memory
  logic        vh_v;                    // the upper half waits
  logic [31:0] vh_d;
  logic [3:0]  vh_m;
  wire         v_go = !vga_we || (sys_ce && vga_ready);
  assign v_free = v_go && !vh_v;
  always_ff @(posedge clk) begin
    if (sys_ce && vga_ready) vga_we <= 1'b0;
    if (v_go && vh_v) begin
      vga_we      <= 1'b1;
      vga_addr[2] <= 1'b1;
      vga_data    <= vh_d;
      vga_mask    <= vh_m;
      vh_v        <= 1'b0;
    end else if (v_free && q0_v && q0.vga) begin
      vga_we   <= 1'b1;
      vga_addr <= {q0.a[12:0], 3'b000};
      vga_data <= q0.d[31:0];
      vga_mask <= q0.be[3:0];
      vh_v     <= 1'b1;
      vh_d     <= q0.d[63:32];
      vh_m     <= q0.be[7:4];
    end
    if (reset) begin vga_we <= 1'b0; vh_v <= 1'b0; end
  end

  // ------------------------------------------------------------------ busy: until everything is in memory and
  // dropped from L1. A register write counts as busy at once (the units need a few clocks to show it).
  logic [2:0]  rb_d, rb_g;
  logic        path_d, path_g;
  wire         path_s = s1_v || s2_v || snp_v;
  always_ff @(posedge clk) begin
    path_d <= d_req || (q0_v && !q0.own) || (q1_v && !q1.own) || path_s;
    path_g <= g_req || (q0_v && q0.own) || (q1_v && q1.own) || path_s || vga_we || vh_v;
    if (r_v && !r_a[3]) rb_d <= 3'd7; else if (rb_d != 3'd0) rb_d <= rb_d - 3'd1;
    if (r_v && r_a[3])  rb_g <= 3'd7; else if (rb_g != 3'd0) rb_g <= rb_g - 3'd1;
    d_busy <= dq_busy || path_d || (rb_d != 3'd0);
    g_busy <= gq_busy || path_g || (rb_g != 3'd0);
    if (reset) begin rb_d <= '0; rb_g <= '0; end
  end
endmodule
