// SPDX-License-Identifier: GPL-3.0-or-later
//
// Quake drawing unit (experimental): draws Quake's lit wall and floor surfaces, with perspective,
// and their depth values into the main memory while the CPU goes on. Only a patched Quake uses it.
// It reads its commands from a list in the main memory.
//
// I/O port D0D4h: read 50h = present and idle, 51h = busy; write bit 0 = enable.
// Idle means: all commands up to the last doorbell drawn, everything written to the DDR3 and
// dropped from the CPU's D-cache.
//
// Registers: 32-bit writes to physical CD080h + 4 * n (uncached, dropped by ram_direct):
//   0 command list address (64 KB aligned); restarts the list (only while idle)
//   1 doorbell: 32-bit words in the list so far (even)
//   2 picture address, 3 depth buffer address (both 8-byte aligned)
//   4 bytes per picture line (a multiple of 8; a depth line is twice that)
// Command list, 32-bit words. All addresses are physical.
//   bit 31 = 0: a span of the current surface: x [9:0], y [19:10], pixels [29:20] (not 0)
//   bit 31 = 1: command [30:24]
//     0 nothing (padding)
//     1 surface: bytes per texture line [8:0], then 14 words: 9 floats, for s/z, t/z and 1/z each
//       the step in x, the step in y and the value at (0, 0); sadjust, tadjust, bbextents,
//       bbextentt (16.16); texture address
//     others: free (monster spans and triangles, lighting: later steps)
//
// As in WinQuake's D_DrawSpans16, s and t are exact every 16 pixels and linear in between.
//   A  s/z, t/z, 1/z at the span's start and every segment's end (shift and add)
//   N  1/z normalized, s/z and t/z shifted with it
//   D  reciprocal (table and one Newton step), s and t, clamped, step per pixel
//   X  a pixel per clock: texture address, cache tags; a miss is requested here and goes on
//   C  waits for the misses in order, texture byte, 64-bit words for picture and depth
// clk is the CPU / DDR3 clock.
module quake_draw (
    input  logic        clk,
    input  logic        reset,

    // CPU writes as ram_direct takes them
    input  logic        en,
    input  logic        cpu_we,
    input  logic [28:0] cpu_addr,       // 64-bit words
    input  logic [7:0]  cpu_be,
    input  logic [63:0] cpu_data,
    output logic        busy,

    // DDR3: one request at a time, taken with u_ack; reads return in order
    output logic        u_req,
    output logic        u_we,
    output logic [24:0] u_addr,
    output logic [7:0]  u_burst,
    output logic [63:0] u_din,
    output logic [7:0]  u_be,
    output logic        u_more,         // there is a request in the next cycle
    input  logic        u_ack,
    input  logic        u_valid,
    input  logic [63:0] u_data,

    // D-cache lines to drop
    output logic        snp_v,
    output logic [27:7] snp_a,
    input  logic        snp_rdy
);
  localparam logic [28:0] WIN = 29'(32'h000C_D080 >> 3);
  localparam int IX = 7;                // texture cache: 2^IX lines of 32 bytes

  // ------------------------------------------------------------------ registers
  logic        s_v, s_hi;
  logic [28:0] s_a;
  logic [31:0] s_d;
  always_ff @(posedge clk) begin
    s_v  <= en && cpu_we && !reset && (cpu_addr[28:3] == WIN[28:3]);
    s_a  <= cpu_addr;
    s_hi <= (cpu_be[3:0] == 4'd0);
    s_d  <= (cpu_be[3:0] == 4'd0) ? cpu_data[63:32] : cpu_data[31:0];
  end
  wire  [3:0]  s_r = {s_a[2:0], s_hi};
  wire         restart = s_v && (s_r == 4'd0);
  logic [27:16] r_ring;
  logic [13:1]  r_wp;
  logic [27:3]  r_fb, r_zb;
  logic [9:3]   r_pitch;
  always_ff @(posedge clk) begin
    if (s_v)
      case (s_r)
        4'd0: begin r_ring <= s_d[27:16]; r_wp <= '0; end
        4'd1: r_wp    <= s_d[13:1];
        4'd2: r_fb    <= s_d[27:3];
        4'd3: r_zb    <= s_d[27:3];
        4'd4: r_pitch <= s_d[9:3];
        default: ;
      endcase
    if (reset) r_wp <= '0;
  end

  // ------------------------------------------------------------------ command fetch
  (* ramstyle = "MLAB, no_rw_check" *) logic [63:0] cf_mem [0:15];
  logic [13:1] cf_ap;                   // next 64-bit word to ask for
  logic [4:0]  cf_n;                    // words held or on their way
  logic [4:0]  cf_wp, cf_rp;
  logic        cr_v;                    // request waiting for the DDR3 port
  logic [3:0]  cr_len;
  logic [12:0] cr_a;
  logic        cr_take, cf_push;
  logic [63:0] cq;
  logic        cq_v, cq_h, cpop;
  wire  [12:0] cf_left = r_wp - cf_ap;
  wire  [3:0]  cf_room = 4'd8 - {1'b0, cf_ap[3:1]};
  wire  [3:0]  cf_len  = (cf_left < {9'd0, cf_room}) ? cf_left[3:0] : cf_room;
  wire         cf_ask  = !cr_v && (cf_left != '0) && (cf_n <= 5'd8);
  wire         cq_ld   = (!cq_v || (cpop && cq_h)) && (cf_wp != cf_rp);
  wire  [31:0] cd = cq_h ? cq[63:32] : cq[31:0];
  always_ff @(posedge clk) begin
    if (cf_push) cf_mem[cf_wp[3:0]] <= u_data;
    if (cr_take) cr_v <= 1'b0;
    if (cf_ask) begin
      cr_v   <= 1'b1;
      cr_len <= cf_len;
      cr_a   <= cf_ap;
      cf_ap  <= cf_ap + {9'd0, cf_len};
    end
    cf_n  <= cf_n + (cf_ask ? {1'b0, cf_len} : 5'd0) - 5'(cq_ld);
    cf_wp <= cf_wp + 5'(cf_push);
    if (cpop) begin
      cq_h <= !cq_h;
      if (cq_h) cq_v <= 1'b0;
    end
    if (cq_ld) begin
      cq    <= cf_mem[cf_rp[3:0]];
      cq_v  <= 1'b1;
      cq_h  <= 1'b0;
      cf_rp <= cf_rp + 5'd1;
    end
    if (reset || restart) begin
      cf_ap <= '0; cf_n <= '0; cf_wp <= '0; cf_rp <= '0; cr_v <= 1'b0; cq_v <= 1'b0; cq_h <= 1'b0;
    end
  end

  // ------------------------------------------------------------------ A: surface set-up, s/z, t/z, 1/z
  // s/z and t/z: 6.34, 1/z: 2.38 fixed point (sums may wrap on the way, the results are in range)
  typedef enum logic [3:0] {A_IDLE, A_WORD, A_FLT, A_START, A_X, A_Y, A_OUT, A_SEG, A_ADD, A_CLR} a_t;
  a_t          as;
  (* ramstyle = "MLAB, no_rw_check" *) logic [39:0] ks [0:3];
  (* ramstyle = "MLAB, no_rw_check" *) logic [39:0] kt [0:3];
  (* ramstyle = "MLAB, no_rw_check" *) logic [39:0] kz [0:3];
  logic [3:0]  wi;                      // surface word
  logic [8:0]  w_w;
  logic [39:0] f_v;
  logic [8:0]  f_r;                     // right shift left to do
  logic [31:0] w_zs;
  logic [39:0] a_s, a_t_, a_z, g_s, g_t, g_z;
  logic [9:0]  a_k;
  logic [9:0]  a_u, a_y, a_n;
  logic        a_go0, a_1st;            // the values are a span's start; the span's first segment
  // the surface in use by the stages behind A
  logic signed [31:0] r_sadj, r_tadj, r_bbs, r_bbt;
  logic [27:0] r_base;
  logic [8:0]  r_w;
  logic [31:0] r_zs;
  logic [7:0]  gen;                     // texture cache generation: a new one per surface

  wire         down_idle;               // stages N to X are empty
  wire         n_rdy, si_rdy;
  wire  [1:0]  k_a = (as == A_START) ? 2'd2 : (as == A_X) ? 2'd1 : 2'd0;
  wire  [39:0] ks_q = ks[k_a], kt_q = kt[k_a], kz_q = kz[k_a];
  // (A_START loads the value at (0, 0) and, a cycle later in A_X's first cycle, nothing: see g_ld)
  logic        g_ld;
  wire         is_z  = (wi >= 4'd6);
  wire  [23:0] f_m   = (cd[30:23] == 8'd0) ? 24'd0 : {1'b1, cd[22:0]};
  wire signed [24:0] f_sm = cd[31] ? -$signed({1'b0, f_m}) : $signed({1'b0, f_m});
  wire signed [9:0]  f_r0 = (is_z ? 10'sd127 : 10'sd131) - $signed({2'b00, cd[30:23]});
  wire  [5:0]  a_seg = (a_n > 10'd16) ? 6'd16 : a_n[5:0];
  wire         a_out = (as == A_OUT) && n_rdy && (!a_go0 || si_rdy);
  assign cpop = cq_v && ((as == A_IDLE) || (as == A_WORD && (wi < 4'd9 || (down_idle))));
  logic [6:0]  clr_i;
  always_ff @(posedge clk) begin
    case (as)
      A_IDLE: if (cq_v) begin
        a_u <= cd[9:0]; a_y <= cd[19:10]; a_n <= cd[29:20];
        w_w <= cd[8:0];
        wi  <= 4'd0;
        if (!cd[31]) as <= A_START;
        else if (cd[30:24] == 7'd1) as <= A_WORD;
      end
      A_WORD: if (cpop) begin
        // (a value too big for the format loses its top bits, like the sums)
        f_v <= (cd[30:23] == 8'd0) ? 40'd0 : (f_r0 < 0) ? {f_sm[16:0], 23'd0} : {f_sm, 15'd0};
        f_r <= (cd[30:23] == 8'd0) ? 9'd0 : (f_r0 < 0) ? ((f_r0 < -10'sd8) ? 9'd0 : 9'(f_r0 + 10'sd8)) : f_r0[8:0];
        case (wi)
          4'd9:  r_sadj <= cd;
          4'd10: r_tadj <= cd;
          4'd11: r_bbs  <= cd;
          4'd12: r_bbt  <= cd;
          default: ;
        endcase
        if (wi == 4'd13) begin
          r_base <= cd[27:0];
          r_w    <= w_w;
          r_zs   <= w_zs;
          gen    <= gen + 8'd1;
          clr_i  <= '0;
          as     <= (&gen) ? A_CLR : A_IDLE;
        end else if (wi < 4'd9) as <= A_FLT;
        else wi <= wi + 4'd1;
      end
      A_FLT:
        if (f_r == 9'd0) begin
          if (wi == 4'd6) w_zs <= f_v[38:7];
          wi <= wi + 4'd1;
          as <= A_WORD;
        end else if (f_r >= 9'd4) begin
          f_v <= {{4{f_v[39]}}, f_v[39:4]};
          f_r <= f_r - 9'd4;
        end else begin
          f_v <= {f_v[39], f_v[39:1]};
          f_r <= f_r - 9'd1;
        end
      A_START: begin                    // value at (0, 0)
        a_s <= ks_q; a_t_ <= kt_q; a_z <= kz_q;
        a_k   <= a_u;
        g_ld  <= 1'b1;
        a_go0 <= 1'b1;
        as    <= A_ADD;
        a_1st <= 1'b1;
      end
      A_X, A_SEG: begin                 // the next step to add: y's, or x's for a segment
        if (as == A_X) begin
          g_s <= ks_q; g_t <= kt_q; g_z <= kz_q;
          a_k <= a_y;
        end else if (a_seg == 6'd16) begin
          g_s <= ks_q << 4; g_t <= kt_q << 4; g_z <= kz_q << 4;
          a_k <= 10'd1;
          if (a_n == 10'd16) begin      // the last segment ends on its last pixel
            g_s <= ks_q; g_t <= kt_q; g_z <= kz_q;
            a_k <= 10'd15;
          end
        end else begin
          g_s <= ks_q; g_t <= kt_q; g_z <= kz_q;
          a_k <= {4'd0, a_seg - 6'd1};
        end
        g_ld <= 1'b0;
        as   <= A_Y;
      end
      A_ADD: begin                      // x's step for the span's start
        g_s <= ks_q; g_t <= kt_q; g_z <= kz_q;
        as  <= A_Y;
      end
      A_Y:                              // value += step * a_k
        if (a_k == '0) as <= g_ld ? A_X : A_OUT;
        else begin
          if (a_k[0]) begin
            a_s <= a_s + g_s; a_t_ <= a_t_ + g_t; a_z <= a_z + g_z;
          end
          g_s <= g_s << 1; g_t <= g_t << 1; g_z <= g_z << 1;
          a_k <= a_k >> 1;
          if (a_k[9:1] == '0) as <= g_ld ? A_X : A_OUT;
        end
      A_OUT: if (a_out) begin
        a_go0 <= 1'b0;
        if (a_go0) as <= A_SEG;
        else begin
          a_1st <= 1'b0;
          a_n   <= a_n - {4'd0, a_seg};
          as    <= (a_n <= 10'd16) ? A_IDLE : A_SEG;
        end
      end
      A_CLR: begin
        clr_i <= clr_i + 7'd1;
        if (&clr_i) begin gen <= 8'd1; as <= A_IDLE; end
      end
      default: as <= A_IDLE;
    endcase
    if (reset) begin as <= A_CLR; clr_i <= '0; end
  end
  wire k_we = (as == A_FLT) && (f_r == 9'd0);
  wire [1:0] k_wa = (wi == 4'd0 || wi == 4'd3 || wi == 4'd6) ? 2'd0 : (wi == 4'd1 || wi == 4'd4 || wi == 4'd7) ? 2'd1 : 2'd2;
  always_ff @(posedge clk) begin
    if (k_we && wi < 4'd3) ks[k_wa] <= f_v;
    if (k_we && wi >= 4'd3 && wi < 4'd6) kt[k_wa] <= f_v;
    if (k_we && wi >= 4'd6) kz[k_wa] <= f_v;
  end

  // the spans' first pixel and depth, for X
  (* ramstyle = "MLAB, no_rw_check" *) logic [49:0] si_mem [0:7];
  logic [2:0]  si_wp, si_rp;
  logic [17:0] a_off;
  logic        si_pop;
  assign si_rdy = (si_wp - si_rp) != 3'd7;
  always_ff @(posedge clk) begin
    a_off <= 18'(a_y * {r_pitch, 3'b000}) + {8'd0, a_u};    // (settled long before A_OUT)
    if (a_out && a_go0) begin
      si_mem[si_wp] <= {a_off, a_z[38:7]};
      si_wp <= si_wp + 3'd1;
    end
    if (si_pop) si_rp <= si_rp + 3'd1;
    if (reset) begin si_wp <= '0; si_rp <= '0; end
  end

  // ------------------------------------------------------------------ N: normalize 1/z
  typedef struct packed {
    logic       go0;                    // a span's start, no pixels
    logic       first, last;
    logic [4:0] n;                      // pixels
  } seg_t;
  logic        n_v;
  seg_t        n_i;
  logic [39:0] n_z;
  logic [47:0] n_s, n_t;
  logic [3:0]  n_e;
  wire         n_ok = n_z[38] || (n_e == 4'd15);
  wire         d_ce;
  wire         n_go = n_v && n_ok && d_ce;
  assign       n_rdy = !n_v || n_go;
  wire         n_4  = (n_z[38:35] == 4'd0) && (n_e < 4'd12);
  always_ff @(posedge clk) begin
    if (n_go) n_v <= 1'b0;
    if (a_out) begin
      n_v <= 1'b1;
      n_i <= {a_go0, a_1st, (a_n <= 10'd16), a_seg[4:0]};
      n_z <= a_z;
      n_s <= {{8{a_s[39]}}, a_s};
      n_t <= {{8{a_t_[39]}}, a_t_};
      n_e <= '0;
    end else if (!n_ok) begin
      n_z <= n_4 ? n_z << 4 : n_z << 1;
      n_s <= n_4 ? n_s << 4 : n_s << 1;
      n_t <= n_4 ? n_t << 4 : n_t << 1;
      n_e <= n_e + (n_4 ? 4'd4 : 4'd1);
    end
    if (reset) n_v <= 1'b0;
  end

  // ------------------------------------------------------------------ D: s = (s/z) / (1/z)
  logic [9:0]  rom_r [0:255];           // 1 / m, m = 1.0 .. 2.0
  logic [25:0] rom_n [0:31];            // 1 / (pixels - 1), 0.25; 16 pixels: see n16
  initial begin
    for (int i = 0; i < 256; i++) rom_r[i] = 10'((1024 * 512 + (513 + 2 * i) / 2) / (513 + 2 * i));
    for (int i = 0; i < 32; i++) rom_n[i] = (i < 2) ? 26'd0 : 26'((1 << 25) / (i - 1));
    rom_n[17] = 26'((1 << 25) / 16);    // a full segment: its end is the next one's start
  end
  logic [9:1]  dv;
  seg_t        d1i, d2i, d3i, d4i, d5i, d6i, d7i, d8i, d9i;
  logic [26:0] d1m;
  logic [9:0]  d1r, d2r, d3r;
  logic signed [26:0] d1s, d1t, d2s, d2t, d3s, d3t, d4s, d4t;
  logic [36:0] d2p;
  logic [26:0] d3c;
  logic [36:0] d4q;
  logic signed [53:0] d5s, d5t;
  logic signed [31:0] d6s, d6t, d7s, d7t, d8s, d8t, d9s, d9t;
  logic signed [31:0] pr_s, pr_t;
  logic signed [26:0] d8ds, d8dt;
  logic signed [26:0] d8n;
  logic signed [53:0] d9ps, d9pt;
  function automatic logic signed [31:0] clamp(input logic signed [31:0] v, input logic signed [31:0] hi, input logic go0);
    logic signed [31:0] lo;
    lo = go0 ? 32'sd0 : 32'sd4096;
    clamp = (v > hi) ? hi : (v < lo) ? lo : v;
  endfunction
  always_ff @(posedge clk)
    if (reset)     dv <= '0;
    else if (d_ce) dv <= {dv[8:1], n_go};
  always_ff @(posedge clk) if (d_ce) begin
    d1i <= n_i; d2i <= d1i; d3i <= d2i; d4i <= d3i; d5i <= d4i; d6i <= d5i; d7i <= d6i; d8i <= d7i; d9i <= d8i;
    d1m <= n_z[38:12];                  // 1.26
    d1r <= rom_r[n_z[37:30]];           // 0.10
    d1s <= n_s[47:21]; d1t <= n_t[47:21];                    // S13.13
    d2p <= d1m * d1r;                   // 1.36
    d2r <= d1r; d2s <= d1s; d2t <= d1t;
    d3c <= 27'(28'h800_0000 - {1'b0, d2p[36:10]});           // 2 - p, 1.26
    d3r <= d2r; d3s <= d2s; d3t <= d2t;
    d4q <= d3c * d3r;                   // 1.36
    d4s <= d3s; d4t <= d3t;
    d5s <= d4s * $signed({1'b0, d4q[36:11]});                // S13.13 * 1.25
    d5t <= d4t * $signed({1'b0, d4q[36:11]});
    d6s <= 32'(d5s >>> 22) + r_sadj;
    d6t <= 32'(d5t >>> 22) + r_tadj;
    d7s <= clamp(d6s, r_bbs, d6i.go0);
    d7t <= clamp(d6t, r_bbt, d6i.go0);
    // step per pixel from the last point
    if (dv[7]) begin pr_s <= d7s; pr_t <= d7t; end
    d8ds <= 27'(d7s - pr_s);
    d8dt <= 27'(d7t - pr_t);
    d8n  <= {1'b0, rom_n[(d7i.n == 5'd16 && !d7i.last) ? 5'd17 : d7i.n]};
    d8s  <= pr_s; d8t <= pr_t;
    d9ps <= d8ds * d8n;
    d9pt <= d8dt * d8n;
    d9s  <= d8s; d9t <= d8t;
  end

  // ------------------------------------------------------------------ X: pixels
  logic        x_v, x_last;
  logic [4:0]  x_n;
  logic signed [31:0] x_s, x_t, x_ds, x_dt;
  logic [17:0] x_off;
  logic [31:0] x_z;
  wire         x_ce;
  wire         x_end = x_v && x_ce && (x_n == 5'd1);
  wire         x_ld  = dv[9] && !d9i.go0 && (!x_v || x_end);
  assign       d_ce  = !dv[9] || d9i.go0 || x_ld;
  assign       si_pop = x_ld && d9i.first;
  typedef struct packed {
    logic        last;
    logic [17:0] off;
    logic [15:0] z;
  } px_t;
  logic        x1_v, x2_v, x3_v;
  px_t         x1, x2, x3;
  logic [8:0]  x1_s, x1_t;
  logic [6:0]  x2_t, x3_t;
  logic [17:0] x2_o;
  logic [27:0] x3_a;
  always_ff @(posedge clk) begin
    if (x_end) x_v <= 1'b0;
    if (x_v && x_ce) begin
      x_s <= x_s + x_ds; x_t <= x_t + x_dt;
      x_z <= x_z + r_zs;
      x_off <= x_off + 18'd1;
      x_n <= x_n - 5'd1;
    end
    if (x_ld) begin
      x_v <= 1'b1;
      x_n <= d9i.n; x_last <= d9i.last;
      x_s <= d9s; x_t <= d9t;
      x_ds <= 32'(d9ps >>> 25); x_dt <= 32'(d9pt >>> 25);
      if (d9i.first) {x_off, x_z} <= si_mem[si_rp];
    end
    if (x_ce) begin
      x1_v <= x_v;
      x1   <= {x_last && (x_n == 5'd1), x_off, x_z[31:16]};
      x1_s <= x_s[24:16]; x1_t <= x_t[24:16];
      x2_v <= x1_v; x2 <= x1;
      x2_o <= x1_t * r_w + {9'd0, x1_s};
      x2_t <= x1_t[6:0];
      x3_v <= x2_v; x3 <= x2;
      x3_a <= r_base + {10'd0, x2_o};
      x3_t <= x2_t;
    end
    if (reset) begin x_v <= 1'b0; x1_v <= 1'b0; x2_v <= 1'b0; x3_v <= 1'b0; end
  end
  assign down_idle = !(n_v || (dv != '0) || x_v || x1_v || x2_v || x3_v);

  // texture cache tags. The line index comes from the texture's row (32-byte blocks along it, 16
  // apart), so a span that crosses many rows does not throw its own lines out
  (* ramstyle = "MLAB, no_rw_check" *) logic [19:0] tag [0:(1 << IX) - 1];
  wire  [IX-1:0] x3_i = x3_t ^ {x3_a[7:5], 4'd0};
  wire  [19:0] x3_tag = {gen, x3_a[16:5]};
  wire         x3_hit = (tag[x3_i] == x3_tag);
  logic        tr_v, tr_take;           // texture request waiting for the DDR3 port
  logic [27:5] tr_a;
  logic [3:0]  tr_out;                  // lines asked for and not yet in the cache
  logic        fl_end;
  logic [5:0]  pf_wp, pf_rp;
  wire         pf_full = (pf_wp - pf_rp) == 6'd32;
  wire         x3_go = x3_v && !pf_full && (x3_hit || ((!tr_v || tr_take) && !tr_out[3]));
  assign       x_ce  = !x3_v || x3_go;
  always_ff @(posedge clk) begin
    if (as == A_CLR) tag[clr_i] <= '0;
    else if (x3_go)  tag[x3_i] <= x3_tag;
    if (tr_take) tr_v <= 1'b0;
    if (x3_go && !x3_hit) begin tr_v <= 1'b1; tr_a <= x3_a[27:5]; end
    tr_out <= tr_out + 4'(x3_go && !x3_hit) - 4'(fl_end);
    if (reset) begin tr_v <= 1'b0; tr_out <= '0; end
  end

  // ------------------------------------------------------------------ C: texture data, output words
  localparam int PW = 1 + IX + 5 + 35;    // (px_t: 35 bits)
  (* ramstyle = "MLAB, no_rw_check" *) logic [PW-1:0] pf_mem [0:31];
  (* ramstyle = "MLAB, no_rw_check" *) logic [63:0] rf_mem [0:31];
  logic [5:0]  rf_wp, rf_rp;            // lines' data as it comes (at most 8 lines)
  logic        rf_push;
  logic        h_v, h_miss;
  logic [IX-1:0] h_i;
  logic [4:0]  h_b;
  px_t         h;
  logic [1:0]  fl_n;
  logic        c_v;
  logic [2:0]  c_b;
  px_t         c;
  logic [63:0] tx_q;
  wire         c_ce;
  wire         h_go  = h_v && !h_miss && c_ce;
  wire         fl_we = h_v && h_miss && (rf_wp != rf_rp);
  assign       fl_end = fl_we && (fl_n == 2'd3);
  wire         h_ld  = (!h_v || h_go) && (pf_wp != pf_rp);
  (* ramstyle = "M10K, no_rw_check" *) logic [63:0] tx_mem [0:(4 << IX) - 1];
  always_ff @(posedge clk) begin
    if (x3_go) pf_mem[pf_wp[4:0]] <= {!x3_hit, x3_i, x3_a[4:0], x3};
    pf_wp <= pf_wp + 6'(x3_go);
    if (rf_push) rf_mem[rf_wp[4:0]] <= u_data;
    rf_wp <= rf_wp + 6'(rf_push);
    rf_rp <= rf_rp + 6'(fl_we);
    if (fl_we) begin
      fl_n <= fl_n + 2'd1;
      if (fl_end) h_miss <= 1'b0;
    end
    if (h_go) h_v <= 1'b0;
    if (h_ld) begin
      {h_miss, h_i, h_b, h} <= pf_mem[pf_rp[4:0]];
      h_v   <= 1'b1;
      pf_rp <= pf_rp + 6'd1;
    end
    if (c_ce) begin
      c_v <= h_go;
      c_b <= h_b[2:0];
      c   <= h;
    end
    if (reset) begin pf_wp <= '0; pf_rp <= '0; rf_wp <= '0; rf_rp <= '0; fl_n <= '0; h_v <= 1'b0; c_v <= 1'b0; end
  end
  always_ff @(posedge clk) begin
    if (fl_we) tx_mem[{h_i, fl_n}] <= rf_mem[rf_rp[4:0]];
    if (c_ce)  tx_q <= tx_mem[{h_i, h_b[4:3]}];
  end

  logic [63:0] gc_d, gz_d, oc_d, oz_d;
  logic [7:0]  gc_b, oc_b;
  logic [3:0]  gz_b, oz_b;
  logic        oc_v, oz_v, oc_take, oz_take;
  logic [24:0] oc_a, oz_a;
  wire         c_cf = c.last || (c.off[2:0] == 3'd7);
  wire         c_zf = c.last || (c.off[1:0] == 2'd3);
  assign       c_ce = !(c_v && ((c_cf && oc_v && !oc_take) || (c_zf && oz_v && !oz_take)));
  always_ff @(posedge clk) begin
    if (oc_take) oc_v <= 1'b0;
    if (oz_take) oz_v <= 1'b0;
    if (c_v && c_ce) begin
      gc_d[{c.off[2:0], 3'b000} +: 8]  <= tx_q[{c_b, 3'b000} +: 8];
      gz_d[{c.off[1:0], 4'b0000} +: 16] <= c.z;
      gc_b[c.off[2:0]] <= 1'b1;
      gz_b[c.off[1:0]] <= 1'b1;
      if (c_cf) begin
        oc_v <= 1'b1;
        oc_a <= r_fb + {10'd0, c.off[17:3]};
        oc_d <= gc_d;
        oc_d[{c.off[2:0], 3'b000} +: 8] <= tx_q[{c_b, 3'b000} +: 8];
        oc_b <= gc_b | (8'd1 << c.off[2:0]);
        gc_b <= '0;
      end
      if (c_zf) begin
        oz_v <= 1'b1;
        oz_a <= r_zb + {9'd0, c.off[17:2]};
        oz_d <= gz_d;
        oz_d[{c.off[1:0], 4'b0000} +: 16] <= c.z;
        oz_b <= gz_b | (4'd1 << c.off[1:0]);
        gz_b <= '0;
      end
    end
    if (reset) begin oc_v <= 1'b0; oz_v <= 1'b0; gc_b <= '0; gz_b <= '0; end
  end

  // ------------------------------------------------------------------ DDR3 requests
  wire u_free = !u_req || u_ack;
  assign tr_take = u_free && tr_v;
  assign oc_take = u_free && !tr_v && oc_v;
  assign oz_take = u_free && !tr_v && !oc_v && oz_v;
  assign cr_take = u_free && !tr_v && !oc_v && !oz_v && cr_v;
  assign u_more  = !u_free || tr_v || oc_v || oz_v || cr_v;
  // whose data comes next
  (* ramstyle = "MLAB, no_rw_check" *) logic [4:0] ow_mem [0:15];
  logic [3:0]  ow_wp, ow_rp, ow_n;
  wire  [4:0]  ow = ow_mem[ow_rp];
  wire         ow_end = u_valid && (ow_n + 4'd1 == ow[3:0]);
  assign cf_push = u_valid && ow[4];
  assign rf_push = u_valid && !ow[4];
  always_ff @(posedge clk) begin
    if (u_free) begin
      u_req   <= tr_v || oc_v || oz_v || cr_v;
      u_we    <= !tr_v && (oc_v || oz_v);
      u_addr  <= tr_v ? {tr_a, 2'b00} : oc_v ? oc_a : oz_v ? oz_a : {r_ring, cr_a};
      u_burst <= tr_v ? 8'd4 : (oc_v || oz_v) ? 8'd1 : {4'd0, cr_len};
      u_din   <= oc_v ? oc_d : oz_d;
      u_be    <= oc_v ? oc_b : {{2{oz_b[3]}}, {2{oz_b[2]}}, {2{oz_b[1]}}, {2{oz_b[0]}}};
    end
    if (tr_take || cr_take) begin
      ow_mem[ow_wp] <= tr_v ? {1'b0, 4'd4} : {1'b1, cr_len};
      ow_wp <= ow_wp + 4'd1;
    end
    if (u_valid) ow_n <= ow_end ? '0 : ow_n + 4'd1;
    if (ow_end) ow_rp <= ow_rp + 4'd1;
    if (reset) begin u_req <= 1'b0; ow_wp <= '0; ow_rp <= '0; ow_n <= '0; end
  end

  // ------------------------------------------------------------------ done: drop the D-cache's lines
  // (32 sets of 128-byte lines; a snoop drops all ways of its set, so one pass drops everything)
  logic        dirty, quiet;
  logic [4:0]  sn_i;
  assign snp_a = {9'h000, 7'h14, sn_i};                      // A0000h: never code
  always_ff @(posedge clk) begin
    quiet <= !(s_v || (r_wp != cf_ap) || (cf_n != '0) || cq_v || (as != A_IDLE) || !down_idle ||
               (pf_wp != pf_rp) || h_v || c_v || oc_v || oz_v || u_req || cr_v);
    if (snp_v && snp_rdy) begin
      sn_i <= sn_i + 5'd1;
      if (&sn_i) begin snp_v <= 1'b0; dirty <= 1'b0; end
    end else if (quiet && dirty && !snp_v) snp_v <= 1'b1;
    if (u_req && u_we) dirty <= 1'b1;
    busy <= s_v || !quiet || dirty || snp_v;
    if (reset) begin snp_v <= 1'b0; dirty <= 1'b0; sn_i <= '0; quiet <= 1'b0; end
  end
endmodule

// DDR3 port shared by the rest of the core (first) and the Quake unit. A request stays up until
// it is taken; read data comes back in request order, a queue remembers whose burst is next.
module quake_ddr_arb (
    input  logic        clk,
    input  logic        reset,

    input  logic        c_rd,
    input  logic        c_we,
    input  logic [24:0] c_addr,
    input  logic [7:0]  c_burst,
    input  logic [63:0] c_din,
    input  logic [7:0]  c_be,
    output logic        c_busy,
    output logic        c_valid,

    input  logic        u_req,
    input  logic        u_we,
    input  logic [24:0] u_addr,
    input  logic [7:0]  u_burst,
    input  logic [63:0] u_din,
    input  logic [7:0]  u_be,
    input  logic        u_more,
    output logic        u_ack,
    output logic        u_valid,

    output logic        m_rd,
    output logic        m_we,
    output logic [24:0] m_addr,
    output logic [7:0]  m_burst,
    output logic [63:0] m_din,
    output logic [7:0]  m_be,
    input  logic        m_busy,
    input  logic        m_valid
);
  logic       gnt;                      // the unit has the port
  (* ramstyle = "MLAB, no_rw_check" *) logic [5:0] own [0:15];
  logic [3:0] wp, rp;
  logic [4:0] n;
  wire  [5:0] o = own[rp];
  wire        g = gnt && u_req;

  assign m_rd    = g ? !u_we  : c_rd && !gnt;
  assign m_we    = g ? u_we   : c_we && !gnt;
  assign m_addr  = gnt ? u_addr  : c_addr;
  assign m_burst = gnt ? u_burst : c_burst;
  assign m_din   = gnt ? u_din   : c_din;
  assign m_be    = gnt ? u_be    : c_be;
  assign c_busy  = gnt || m_busy;
  assign u_ack   = g && !m_busy;
  assign c_valid = m_valid && !o[5];
  assign u_valid = m_valid && o[5];
  wire        last = m_valid && (n + 5'd1 == o[4:0]);
  always_ff @(posedge clk) begin
    gnt <= (g && m_busy) || (u_more && !c_rd && !c_we);
    if (m_rd && !m_busy) begin
      own[wp] <= {gnt, m_burst[4:0]};
      wp <= wp + 4'd1;
    end
    if (m_valid) n <= last ? '0 : n + 5'd1;
    if (last) rp <= rp + 4'd1;
    if (reset) begin gnt <= 1'b0; wp <= '0; rp <= '0; n <= '0; end
  end
endmodule
