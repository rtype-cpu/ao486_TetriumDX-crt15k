// SPDX-License-Identifier: GPL-3.0-or-later
//
// Quake drawing unit (experimental): draws Quake's lit wall and floor surfaces, with perspective,
// and their depth values into the main memory while the CPU goes on. Only a patched Quake uses it.
// It reads its commands from a list in the main memory.
//
// I/O port D0D4h: read 5Ch = present and idle (58h: a unit without water, 50h: without command 5 too), bit 0 = busy; write bit 0 = enable.
// Idle means: all commands up to the last doorbell drawn and everything written to the L2 cache.
//
// Registers: 32-bit writes to physical 1CD0D080h + 4 * n (taken out by quake_l2_port.sv, which
// passes them on as CD080h + 4 * n):
//   0 command list address (64 KB aligned); restarts the list (only while idle)
//   1 doorbell: 32-bit words in the list so far (even)
//   2 picture address, 3 depth buffer address (both 8-byte aligned)
//   4 bytes per picture line (a multiple of 8; a depth line is twice that)
//   5 address of the monsters' ring (128 KB, aligned), and start loading the light table, 6 its next
//     4 bytes (64 rows of 256)
//   7 span table address (4 KB aligned)
// Command list, 32-bit words. All addresses are physical.
//   bit 31 = 0: a span of the current surface: x [9:0], y [19:10], pixels [29:20] (not 0)
//   bit 31 = 1: command [30:24]
//     0 nothing (padding)
//     1 surface: bytes per texture line [8:0], water [9] (see below), then 14 words: 9 floats, for s/z, t/z and 1/z each
//       the step in x, the step in y and the value at (0, 0); sadjust, tadjust, bbextents,
//       bbextentt (16.16); texture address
//     2 finish everything before; from then on compare spans with the depth buffer ([0] = 1) or not
//     3 the current surface's spans: number of the first [15:0] in the span table. An entry is 64 bits:
//       a span as above and the low 13 bits of the next entry's number (0: that was the last)
//     4 all walls are in the list: when they are done, draw the monsters from quake_geo.sv
//     5 mix a surface's texture and light into the surface cache (R_DrawSurface): mip level [1:0], blocks
//       across [6:2] and down [11:7], bytes per texture line [20:12]; then texture address; target address;
//       first s [8:0] and t [17:9], texture lines [27:18]; then the light at the blocks' corners, line by
//       line, two per word ([13:0], [29:16]), a line starts with a new word. The light table must be loaded.
//
// Water (Turbulent8): the texture has 64 x 64 texels and every pixel's s and t are bent by a sine of the
// other one. The command also has the sine's phase [16:10], and [17] = 1 if the surface before had the
// same texture and it is still in the texture cache.
//
// As in WinQuake's D_DrawSpans16, s and t are exact every 16 pixels and linear in between.
//   A  s/z, t/z, 1/z at the span's start and every segment's end (shift and add)
//   N  1/z normalized, s/z and t/z shifted with it
//   D  reciprocal (table and one Newton step), s and t, clamped, step per pixel
//   X  a pixel per clock: texture address, cache tags; a miss is requested here and goes on
//   C  waits for the misses in order, texture byte, light table, 64-bit words for picture and depth
// Monsters (quake_geo.sv, m_ port): a word at a time. 0 skin address, 1 its width; per triangle 2 to 5
// the steps along a line of s, t (16.16), light (8.8), 1/z; per span 8 to 11 their first values, 12 place
// [17:0] and pixels [27:18]. They go through a ring in memory to X; pixels are compared with the depth
// buffer. The unit isn't busy with them before command 4.
// clk is the CPU / DDR3 clock.
(* altera_attribute = "-name AUTO_SHIFT_REGISTER_RECOGNITION OFF" *)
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
    // monster triangles and spans from quake_geo.sv
    input  logic        m_v,
    input  logic [3:0]  m_a,
    input  logic [31:0] m_d,
    output logic        m_rdy,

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
  logic [27:12] r_sb;
  logic [11:0]  cm_i;
  always_ff @(posedge clk) begin
    if (s_v)
      case (s_r)
        4'd0: begin r_ring <= s_d[27:16]; r_wp <= '0; end
        4'd1: r_wp    <= s_d[13:1];
        4'd2: r_fb    <= s_d[27:3];
        4'd3: r_zb    <= s_d[27:3];
        4'd4: r_pitch <= s_d[9:3];
        4'd5: begin cm_i <= '0; r_mb <= s_d[27:17]; end
        4'd6: cm_i    <= cm_i + 12'd1;
        4'd7: r_sb    <= s_d[27:12];
        default: ;
      endcase
    if (reset) r_wp <= '0;
  end

  // ------------------------------------------------------------------ command fetch
  // (This buffer, mf_mem and rf_mem are M10Ks, read a clock ahead: a word can be taken two clocks after
  // it was written.)
  (* ramstyle = "M10K, no_rw_check" *) logic [63:0] cf_mem [0:15];
  logic [63:0] cf_o;
  logic [13:1] cf_ap;                   // next 64-bit word to ask for
  logic [4:0]  cf_n;                    // words held or on their way
  logic [4:0]  cf_wp, cf_rp, cf_wq;     // cf_wq: words that can be taken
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
  wire         cq_ld   = (!cq_v || (cpop && cq_h)) && (cf_wq != cf_rp);
  wire  [4:0]  cf_rn   = cf_rp + 5'(cq_ld);
  wire  [31:0] cd = cq_h ? cq[63:32] : cq[31:0];
  always_ff @(posedge clk) begin
    if (cf_push) cf_mem[cf_wp[3:0]] <= u_data;
    cf_o  <= cf_mem[cf_rn[3:0]];
    cf_wq <= cf_wp;
    cf_rp <= cf_rn;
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
      cq    <= cf_o;
      cq_v  <= 1'b1;
      cq_h  <= 1'b0;
    end
    if (reset || restart) begin
      cf_ap <= '0; cf_n <= '0; cf_wp <= '0; cf_rp <= '0; cf_wq <= '0; cr_v <= 1'b0; cq_v <= 1'b0; cq_h <= 1'b0;
    end
  end

  // ------------------------------------------------------------------ monsters: words from quake_geo.sv
  // They are packed to 128-bit items (a skin, a triangle's steps, a span) and kept in a ring in the main
  // memory, so that quake_geo.sv can go on while the walls are still being drawn. They are taken from
  // there once command 4 has been seen: then all walls are done.
  localparam int MI = 13;               // items in the ring: 2^MI
  logic [27:17] r_mb;
  logic         r_mgo;
  logic [31:0]  mc_s, mc_t;             // being collected
  logic [15:0]  mc_l;
  logic [31:0]  mc_z;
  logic         mp_v, mp_h, mp_take;    // an item on its way to the ring; its second half
  logic [127:0] mp_d;
  logic [MI:0]  mp_wp, mp_ap, mp_rp;    // items written, asked for, taken out
  logic         mr_v, mr_2, mr_take;    // a read of one or two items
  logic [MI-1:0] mr_a;
  logic         mf_push;
  (* ramstyle = "M10K, no_rw_check" *) logic [63:0] mf_mem [0:15];
  logic [63:0]  mf_o;
  logic [4:0]   mf_wp, mf_rp, mf_wq;
  logic [3:0]   mf_n;                   // items (asked for or here) that have a place in mf_mem: at most 8
  logic         mt_h, mt_hh, mt_we, m_ld, pipe_quiet, a_free;
  logic [127:0] mt;
  logic [31:0]  mr_s, mr_t;
  logic [15:0]  mr_l;
  wire  [MI:0]  mp_n   = mp_wp - mp_ap;
  wire          mr_ask = !mr_v && (mp_n != '0) && r_mgo && (mf_n <= 4'd6);
  wire          mr_two = (mp_n >= 2) && !mp_ap[0];
  wire          m_pend = mp_v || (mp_wp != mp_rp);
  wire  [1:0]   mt_a   = mt[127:126];   // 0 skin, 1 steps, 2 span
  // a new skin or triangle waits until everything before it is on its way to memory
  wire          mt_go  = mt_a[1] ? m_ld : (pipe_quiet && a_free);
  assign        mt_we  = mt_h && mt_go;
  assign        m_rdy  = !mp_v && ((mp_wp - mp_rp) < (MI+1)'((1 << MI) - 4));
  wire          mp_pop = (!mt_h || mt_we) && (mf_wq != mf_rp);   // half an item
  wire  [4:0]   mf_rn  = mf_rp + 5'(mp_pop);
  always_ff @(posedge clk) begin
    if (mp_take) begin
      mp_h <= !mp_h;
      if (mp_h) begin mp_v <= 1'b0; mp_wp <= mp_wp + 1'd1; end
    end
    if (m_v)
      case (m_a)
        4'd0, 4'd2, 4'd8:  mc_s <= m_d;
        4'd3, 4'd9:        mc_t <= m_d;
        4'd4, 4'd10:       mc_l <= m_d[15:0];
        4'd11:             mc_z <= m_d;
        4'd1:  begin mp_v <= 1'b1; mp_d <= {2'd0, 85'd0, m_d[8:0], 4'd0, mc_s[27:0]}; end
        4'd5:  begin mp_v <= 1'b1; mp_d <= {2'd1, 28'd0, m_d, mc_l, mc_t[24:0], mc_s[24:0]}; end
        4'd12: begin mp_v <= 1'b1; mp_d <= {2'd2, m_d[27:0], mc_z, mc_l, mc_t[24:0], mc_s[24:0]}; end
        default: ;
      endcase
    if (mr_take) mr_v <= 1'b0;
    if (mr_ask) begin
      mr_v  <= 1'b1;
      mr_2  <= mr_two;
      mr_a  <= mp_ap[MI-1:0];
      mp_ap <= mp_ap + (mr_two ? (MI+1)'(2) : (MI+1)'(1));
    end
    mf_n <= mf_n + (mr_ask ? (mr_two ? 4'd2 : 4'd1) : 4'd0) - 4'(mp_pop && mt_hh);
    if (mf_push) mf_mem[mf_wp[3:0]] <= u_data;
    mf_wp <= mf_wp + 5'(mf_push);
    mf_o  <= mf_mem[mf_rn[3:0]];
    mf_wq <= mf_wp;
    mf_rp <= mf_rn;
    if (mt_we) begin mt_h <= 1'b0; mp_rp <= mp_rp + 1'd1; end
    if (mp_pop) begin
      if (mt_hh) mt[127:64] <= mf_o;
      else       mt[63:0]   <= mf_o;
      mt_hh <= !mt_hh;
      if (mt_hh) mt_h <= 1'b1;
    end
    if (mt_we && (mt_a == 2'd1)) begin
      mr_s <= {7'd0, mt[24:0]};
      mr_t <= {7'd0, mt[49:25]};
      mr_l <= mt[65:50];
    end
    if (reset) begin
      mp_v <= 1'b0; mp_h <= 1'b0; mp_wp <= '0; mp_ap <= '0; mp_rp <= '0; mr_v <= 1'b0;
      mf_wp <= '0; mf_rp <= '0; mf_wq <= '0; mf_n <= '0; mt_h <= 1'b0; mt_hh <= 1'b0;
    end
  end

  // ------------------------------------------------------------------ A: surface set-up, s/z, t/z, 1/z
  // s/z and t/z: 6.34, 1/z: 2.38 fixed point (sums may wrap on the way, the results are in range)
  typedef enum logic [3:0] {A_IDLE, A_WORD, A_FLT, A_START, A_X, A_Y, A_OUT, A_SEG, A_ADD, A_CLR, A_BLK} a_t;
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
  logic        r_tb, w_tb, w_same;      // water
  logic [6:0]  r_tph, w_tph;            // and the sine's phase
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
  // a surface's list of spans: the next one is read while the unit is busy with the one before
  logic        l_on, l_v, l_wait, lr_v, lr_take, l_push;
  logic [15:0] l_i;                     // next entry
  logic [31:0] l_q;
  logic        r_cmp;                   // spans are compared with the depth buffer
  wire  [31:0] a_c   = l_on ? l_q : cd;
  wire         a_sp  = l_on ? l_v : (cq_v && !cd[31]);
  wire         l_go  = cpop && (as == A_IDLE) && cd[31] && (cd[30:24] == 7'd3) && (cd[12:0] != '0);
  wire         l_ask = l_on && !l_v && !l_wait && (l_i[12:0] != '0);
  always_ff @(posedge clk) begin
    if (lr_take) lr_v <= 1'b0;
    if (l_ask) begin lr_v <= 1'b1; l_wait <= 1'b1; end
    if (l_on && l_v && (as == A_IDLE)) begin
      l_v <= 1'b0;
      if (l_i[12:0] == '0) l_on <= 1'b0;
    end
    if (l_push) begin l_v <= 1'b1; l_wait <= 1'b0; {l_i[12:0], l_q} <= u_data[44:0]; end
    if (l_go) begin l_on <= 1'b1; l_i <= cd[15:0]; end
    if (cpop && (as == A_IDLE) && cd[31] && (cd[30:24] == 7'd2)) r_cmp <= cd[0];
    if (cpop && (as == A_IDLE) && cd[31] && (cd[30:24] == 7'd4)) r_mgo <= 1'b1;
    if (reset || restart) begin l_on <= 1'b0; l_v <= 1'b0; l_wait <= 1'b0; lr_v <= 1'b0; r_cmp <= 1'b0; r_mgo <= 1'b0; end
  end
  typedef enum logic [2:0] {B_TEX, B_DST, B_ST, B_LGT, B_ROW, B_STEP, B_LEFT, B_GO} b_t;
  b_t          bs;
  logic        b_pop, b_end, r_blk;     // command 5 is at work
  assign cpop = cq_v && (((as == A_BLK) && b_pop) || (as == A_IDLE && !l_on && !(cd[31] && ((cd[30:24] == 7'd2) || (cd[30:24] == 7'd4) || (cd[30:24] == 7'd5)) && !(down_idle && pipe_quiet))) || (as == A_WORD && (wi < 4'd9 || (down_idle))));
  logic [6:0]  clr_i;
  always_ff @(posedge clk) begin
    case (as)
      A_IDLE: begin
        a_u <= a_c[9:0]; a_y <= a_c[19:10]; a_n <= a_c[29:20];
        w_w <= cd[8:0]; w_tb <= cd[9]; w_tph <= cd[16:10]; w_same <= cd[17];
        wi  <= 4'd0;
        if (a_sp) as <= A_START;
        else if (!l_on && cq_v && (cd[30:24] == 7'd1)) as <= A_WORD;
        else if (cpop && (cd[30:24] == 7'd5)) begin
          r_w   <= cd[20:12];
          r_tb  <= 1'b0;
          gen   <= gen + 8'd1;
          clr_i <= '0;
          as    <= (&gen) ? A_CLR : A_BLK;
        end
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
          r_tb   <= w_tb;
          r_tph  <= w_tph;
          clr_i  <= '0;
          if (w_same) as <= A_IDLE;
          else begin
            gen  <= gen + 8'd1;
            as   <= (&gen) ? A_CLR : A_IDLE;
          end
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
        if (&clr_i) begin gen <= 8'd1; as <= r_blk ? A_BLK : A_IDLE; end
      end
      A_BLK: begin
        if (b_pop && cq_v && (bs == B_TEX)) r_base <= cd[27:0];
        if (b_end) as <= A_IDLE;
      end
      default: as <= A_IDLE;
    endcase
    // a monster's skin, steps (the walls are done then)
    if (mt_we && (mt_a == 2'd0)) begin
      r_base <= mt[27:0];
      r_w    <= mt[40:32];
      r_tb   <= 1'b0;
      gen    <= gen + 8'd1;
      if (&gen) begin as <= A_CLR; clr_i <= '0; end
    end
    if (mt_we && (mt_a == 2'd1)) r_zs <= mt[97:66];
    if (reset) begin as <= A_CLR; clr_i <= '0; end
  end
  wire k_we = (as == A_FLT) && (f_r == 9'd0);
  wire [1:0] k_wa = (wi == 4'd0 || wi == 4'd3 || wi == 4'd6) ? 2'd0 : (wi == 4'd1 || wi == 4'd4 || wi == 4'd7) ? 2'd1 : 2'd2;
  always_ff @(posedge clk) begin
    if (k_we && wi < 4'd3) ks[k_wa] <= f_v;
    if (k_we && wi >= 4'd3 && wi < 4'd6) kt[k_wa] <= f_v;
    if (k_we && wi >= 4'd6) kz[k_wa] <= f_v;
  end

  // ------------------------------------------------------------------ B: command 5, lit surfaces
  // Every line of a block is a span for X, with the light's step along it. As in R_DrawSurfaceBlock8 the
  // light starts at the right end.
  logic        b_fin;                   // all spans are given to X
  logic [1:0]  b_mip;
  logic [4:0]  b_nh, b_nv, b_i;
  logic [27:3] r_bd;
  logic [17:0] b_off;
  logic [8:0]  b_s0, b_s, b_t_;
  logic [9:0]  b_tm;
  logic [3:0]  b_y;
  logic        b_1st, b_h, b_lv;
  logic [13:0] b_new, b_l, b_r;
  logic signed [14:0] b_dl;
  logic [13:0] b_lt;                    // light of the span's first pixel
  (* ramstyle = "MLAB, no_rw_check" *) logic [13:0] b_nx [0:31];    // the light at the blocks' lower corners,
  (* ramstyle = "MLAB, no_rw_check" *) logic [13:0] b_ac [0:31];    // on the current line,
  (* ramstyle = "MLAB, no_rw_check" *) logic signed [14:0] b_sp [0:31];    // its step per line
  logic        b_ld;
  function automatic logic signed [14:0] bshr(input logic signed [14:0] v, input logic [1:0] mip);
    case (mip)
      2'd0:    bshr = v >>> 4;
      2'd1:    bshr = v >>> 3;
      2'd2:    bshr = v >>> 2;
      default: bshr = v >>> 1;
    endcase
  endfunction
  wire  [4:0]  b_bs   = 5'd16 >> b_mip;
  wire  [3:0]  b_bm   = 4'd15 >> b_mip;
  wire  [13:0] b_nq   = b_nx[b_i];
  wire  [13:0] b_aq   = b_ac[b_i];
  wire signed [14:0] b_sq = b_sp[b_i];
  wire         b_on   = (as == A_BLK) && !b_fin;
  wire         b_lwe  = b_on && (bs == B_LGT) && b_lv;
  wire         b_rwe  = b_on && (bs == B_ROW);
  wire         b_last = (b_i == b_nh);
  wire  [8:0]  b_sn   = b_s + {4'd0, b_bs};
  wire  [8:0]  b_tn   = b_t_ + 9'd1;
  assign       b_pop  = !b_fin && ((bs == B_TEX) || (bs == B_DST) || (bs == B_ST) || ((bs == B_LGT) && !b_lv && (b_h || b_last)));
  assign       b_end  = b_fin && down_idle && pipe_quiet;
  always_ff @(posedge clk) begin
    if (b_lwe) b_nx[b_i] <= b_new;
    if (b_lwe) b_sp[b_i] <= bshr($signed({1'b0, b_new}) - $signed({1'b0, b_nq}), b_mip);
    if (b_lwe || b_rwe) b_ac[b_i] <= b_lwe ? b_nq : 14'(b_aq + b_sq[13:0]);
  end
  always_ff @(posedge clk) begin
    if ((as == A_IDLE) && cpop && cd[31] && (cd[30:24] == 7'd5)) begin
      r_blk <= 1'b1;
      b_mip <= cd[1:0]; b_nh <= cd[6:2]; b_nv <= cd[11:7];
      bs    <= B_TEX;
      b_fin <= 1'b0;
      b_1st <= 1'b1; b_h <= 1'b0; b_lv <= 1'b0;
      b_i   <= '0; b_y <= '0;
    end
    if (b_on)
      case (bs)
        B_TEX: if (cq_v) bs <= B_DST;
        B_DST: if (cq_v) begin r_bd <= cd[27:3]; b_off <= {15'd0, cd[2:0]}; bs <= B_ST; end
        B_ST:  if (cq_v) begin b_s0 <= cd[8:0]; b_s <= cd[8:0]; b_t_ <= cd[17:9]; b_tm <= cd[27:18]; bs <= B_LGT; end
        B_LGT:                          // a line of corners
          if (b_lv) begin
            b_lv <= 1'b0;
            b_i  <= b_last ? 5'd0 : b_i + 5'd1;
            if (b_last) begin
              b_1st <= 1'b0;
              if (!b_1st) bs <= B_ROW;
            end
          end else if (cq_v) begin
            b_new <= b_h ? cd[29:16] : cd[13:0];
            b_h   <= !b_h && !b_last;
            b_lv  <= 1'b1;
          end
        B_ROW: begin
          b_r <= b_aq;
          if (b_i == '0) begin b_l <= b_aq; b_i <= 5'd1; end
          else bs <= B_STEP;
        end
        B_STEP: begin
          b_dl <= bshr($signed({1'b0, b_l}) - $signed({1'b0, b_r}), b_mip);
          b_l  <= b_r;
          bs   <= B_LEFT;
        end
        B_LEFT: begin
          b_lt <= 14'(b_r + (b_dl[13:0] << (3'd4 - {1'b0, b_mip})) - b_dl[13:0]);
          bs   <= B_GO;
        end
        default: if (b_ld) begin
          b_off <= b_off + {13'd0, b_bs};
          b_s   <= (b_sn == r_w) ? 9'd0 : b_sn;
          b_i   <= b_i + 5'd1;
          bs    <= B_ROW;
          if (b_last) begin
            b_s  <= b_s0;
            b_i  <= '0;
            b_t_ <= ({1'b0, b_tn} == b_tm) ? 9'd0 : b_tn;
            b_y  <= b_y + 4'd1;
            if (b_y == b_bm) begin
              b_y  <= '0;
              b_nv <= b_nv - 5'd1;
              bs   <= B_LGT;
              if (b_nv == 5'd1) b_fin <= 1'b1;
            end
          end
        end
      endcase
    if ((as == A_BLK) && b_end) begin r_blk <= 1'b0; b_fin <= 1'b0; end
    if (reset) begin r_blk <= 1'b0; b_fin <= 1'b0; end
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
  function automatic logic signed [31:0] clamp(input logic signed [31:0] v, input logic signed [31:0] hi, input logic go0, input logic tb);
    logic signed [31:0] lo;
    lo = go0 ? 32'sd0 : tb ? 32'sd16 : 32'sd4096;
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
    d7s <= clamp(d6s, r_bbs, d6i.go0, r_tb);
    d7t <= clamp(d6t, r_bbt, d6i.go0, r_tb);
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
  logic [9:0]  x_n;
  logic        x_m, x_1;                // a monster's; a span's first pixel
  logic [15:0] x_l, x_dl;
  logic signed [31:0] x_s, x_t, x_ds, x_dt;
  logic [17:0] x_off;
  logic [31:0] x_z;
  wire         x_ce;
  wire         x_end = x_v && x_ce && (x_n == 10'd1);
  wire         x_ld  = dv[9] && !d9i.go0 && (!x_v || x_end);
  assign       d_ce  = !dv[9] || d9i.go0 || x_ld;
  assign       si_pop = x_ld && d9i.first;
  assign       m_ld   = mt_h && mt_a[1] && (!x_v || x_end);
  assign       b_ld   = b_on && (bs == B_GO) && (!x_v || x_end);
  typedef struct packed {
    logic        last;
    logic [17:0] off;
    logic [15:0] z;
    logic        mob, zrd;              // compare the depth; the first pixel in a depth word
    logic [5:0]  l;
  } px_t;
  logic        x1_v, x2_v, x3_v;
  px_t         x1, x2, x3;
  logic [8:0]  x1_s, x1_t;
  logic [6:0]  x2_t, x3_t;
  logic [17:0] x2_o;
  logic [27:0] x3_a;
  // water: s + sine(t), t + sine(s). The sine is 8 + 8 * sin, 16.16, without its lowest bit
  localparam logic [2559:0] SINE = {     // entry 127 first
    160'h3cdbf39ba0369be338383072e2d6be2a70527820,
    160'h24a2d21d491f18d1c71719dff176601505112beb,
    160'h109430e86f0c9830ac92091ae078e90625004df2,
    160'h03bdb02c1701eaf013ac00b15004ee0013b00000,
    160'h0013b004ee00b15013ad01eb002c1803bdc04df2,
    160'h06251078ea091b00ac930c9840e8701094412bec,
    160'h150531766219e011c7191f18f21d4a24a2f27822,
    160'h2a7072d6c0307303383a369c039ba23cdc140000,
    160'h4323f4645f496414c7c64f8d052940558fa587de,
    160'h5b5d15e2b660e71638e7661ff6899e6afad6d414,
    160'h6f6bc717907367c7536d76e507871679daf7b20d,
    160'h7c4247d3e87e14f7ec537f4ea7fb117fec47ffff,
    160'h7fec47fb117f4ea7ec527e14f7d3e87c4247b20d,
    160'h79daf7871676e507536c7367b7178f6f6bb6d413,
    160'h6afad6899e661fe638e760e705e2b55b5d0587de,
    160'h558f9529404f8cf4c7c5496404645e4323e40000};
  (* ramstyle = "M10K" *) logic [19:0] rom_t [0:127];
  initial for (int i = 0; i < 128; i++) rom_t[i] = SINE[20 * i +: 20];
  logic [19:0] x1_ws, x1_wt;
  logic [15:0] x1_fs, x1_ft;            // the fractions
  logic [11:0] x2_w;
  logic        x2_tb;
  wire  [21:0] x1_bs = {x1_s[5:0], x1_fs} + {1'b0, x1_ws, 1'b0};
  wire  [21:0] x1_bt = {x1_t[5:0], x1_ft} + {1'b0, x1_wt, 1'b0};
  always_ff @(posedge clk) if (x_ce) x1_ws <= rom_t[x_t[22:16] + r_tph];
  always_ff @(posedge clk) if (x_ce) x1_wt <= rom_t[x_s[22:16] + r_tph];
  always_ff @(posedge clk) begin
    if (x_end) x_v <= 1'b0;
    if (x_v && x_ce) begin
      x_s <= x_s + x_ds; x_t <= x_t + x_dt;
      x_z <= x_z + r_zs;
      x_off <= x_off + 18'd1;
      x_n <= x_n - 10'd1;
      x_l <= x_l + x_dl;
      x_1 <= 1'b0;
    end
    if (x_ld) begin
      x_v <= 1'b1;
      x_n <= {5'd0, d9i.n}; x_last <= d9i.last; x_m <= 1'b0; x_1 <= d9i.first;
      x_s <= d9s; x_t <= d9t;
      x_ds <= 32'(d9ps >>> 25); x_dt <= 32'(d9pt >>> 25);
      if (d9i.first) {x_off, x_z} <= si_mem[si_rp];
    end
    if (m_ld) begin
      x_v <= 1'b1; x_m <= 1'b1; x_1 <= 1'b1; x_last <= 1'b1;
      x_n <= mt[125:116]; x_off <= mt[115:98];
      x_s <= {7'd0, mt[24:0]}; x_t <= {7'd0, mt[49:25]}; x_l <= mt[65:50]; x_z <= mt[97:66];
      x_ds <= mr_s; x_dt <= mr_t; x_dl <= mr_l;
    end
    if (b_ld) begin                     // a line of a block
      x_v <= 1'b1; x_m <= 1'b1; x_1 <= 1'b1; x_last <= 1'b1;
      x_n <= {5'd0, b_bs}; x_off <= b_off;
      x_s <= {7'd0, b_s, 16'd0}; x_t <= {7'd0, b_t_, 16'd0}; x_l <= {2'd0, b_lt};
      x_ds <= 32'd65536; x_dt <= '0; x_dl <= -(16'(b_dl));
    end
    if (x_ce) begin
      x1_v <= x_v;
      x1   <= {x_last && (x_n == 10'd1), x_off, x_z[31:16], x_m, !r_blk && (x_m || r_cmp) && (x_1 || (x_off[1:0] == 2'd0)), x_l[13:8]};
      x1_s <= x_s[24:16]; x1_t <= x_t[24:16];
      x2_v <= x1_v; x2 <= x1;
      x2_o <= x1_t * r_w + {9'd0, x1_s};
      // (its rows are spread so that a whole 64 x 64 texture fits into the cache)
      x2_t <= r_tb ? {x1_bt[20], x1_bt[21:16]} : x1_t[6:0];
      x1_fs <= x_s[15:0]; x1_ft <= x_t[15:0];
      x2_w  <= {x1_bt[21:16], x1_bs[21:16]};
      x2_tb <= r_tb;
      x3_v <= x2_v; x3 <= x2;
      x3_a <= r_base + {10'd0, x2_tb ? {6'd0, x2_w} : x2_o};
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
  logic        zr_v, zr_take;           // depth word to read
  logic [24:0] zr_a;
  logic [3:0]  zr_out;                  // asked for, not yet used (at most 8)
  logic        zf_pop;
  wire         x3_go = x3_v && !pf_full && (x3_hit || ((!tr_v || tr_take) && !tr_out[3])) &&
                       (!x3.zrd || ((!zr_v || zr_take) && !zr_out[3]));
  assign       x_ce  = !x3_v || x3_go;
  always_ff @(posedge clk) begin
    if (as == A_CLR) tag[clr_i] <= '0;
    else if (x3_go)  tag[x3_i] <= x3_tag;
    if (tr_take) tr_v <= 1'b0;
    if (x3_go && !x3_hit) begin tr_v <= 1'b1; tr_a <= x3_a[27:5]; end
    tr_out <= tr_out + 4'(x3_go && !x3_hit) - 4'(fl_end);
    if (zr_take) zr_v <= 1'b0;
    if (x3_go && x3.zrd) begin zr_v <= 1'b1; zr_a <= r_zb + {9'd0, x3.off[17:2]}; end
    zr_out <= zr_out + 4'(x3_go && x3.zrd) - 4'(zf_pop);
    if (reset) begin tr_v <= 1'b0; tr_out <= '0; zr_v <= 1'b0; zr_out <= '0; end
  end

  // ------------------------------------------------------------------ C: texture data, output words
  localparam int PW = 1 + IX + 5 + 43;    // (px_t: 43 bits)
  (* ramstyle = "MLAB, no_rw_check" *) logic [PW-1:0] pf_mem [0:31];
  (* ramstyle = "M10K, no_rw_check" *) logic [63:0] rf_mem [0:31];
  logic [63:0] rf_o;
  logic [5:0]  rf_wp, rf_rp, rf_wq;     // lines' data as it comes (at most 8 lines)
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
  (* ramstyle = "MLAB, no_rw_check" *) logic [63:0] zf_mem [0:7];
  logic [3:0]  zf_wp, zf_rp;
  logic        zf_push;
  logic [63:0] z_old;
  wire         h_go  = h_v && !h_miss && c_ce && (!h.zrd || (zf_wp != zf_rp));
  assign       zf_pop = h_go && h.zrd;
  always_ff @(posedge clk) begin
    if (zf_push) zf_mem[zf_wp[2:0]] <= u_data;
    zf_wp <= zf_wp + 4'(zf_push);
    if (zf_pop) z_old <= zf_mem[zf_rp[2:0]];
    zf_rp <= zf_rp + 4'(zf_pop);
    if (reset) begin zf_wp <= '0; zf_rp <= '0; end
  end
  wire         fl_we = h_v && h_miss && (rf_wq != rf_rp);
  wire  [5:0]  rf_rn = rf_rp + 6'(fl_we);
  assign       fl_end = fl_we && (fl_n == 2'd3);
  wire         h_ld  = (!h_v || h_go) && (pf_wp != pf_rp);
  (* ramstyle = "M10K, no_rw_check" *) logic [63:0] tx_mem [0:(4 << IX) - 1];
  always_ff @(posedge clk) begin
    if (x3_go) pf_mem[pf_wp[4:0]] <= {!x3_hit, x3_i, x3_a[4:0], x3};
    pf_wp <= pf_wp + 6'(x3_go);
    if (rf_push) rf_mem[rf_wp[4:0]] <= u_data;
    rf_wp <= rf_wp + 6'(rf_push);
    rf_o  <= rf_mem[rf_rn[4:0]];
    rf_wq <= rf_wp;
    rf_rp <= rf_rn;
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
    if (reset) begin pf_wp <= '0; pf_rp <= '0; rf_wp <= '0; rf_rp <= '0; rf_wq <= '0; fl_n <= '0; h_v <= 1'b0; c_v <= 1'b0; end
  end
  always_ff @(posedge clk) begin
    if (fl_we) tx_mem[{h_i, fl_n}] <= rf_o;
    if (c_ce)  tx_q <= tx_mem[{h_i, h_b[4:3]}];
  end

  // the monsters' light, depth compare
  (* ramstyle = "M10K, no_rw_check" *) logic [31:0] cm0 [0:2047];
  (* ramstyle = "M10K, no_rw_check" *) logic [31:0] cm1 [0:2047];
  logic [63:0] cm_q;
  logic        e_v, e_ok;
  px_t         e;
  logic [2:0]  e_b;
  logic [7:0]  e_tx;
  wire  [7:0]  c_tx = tx_q[{c_b, 3'b000} +: 8];
  wire  [7:0]  e_c  = e.mob ? cm_q[{e_b, 3'b000} +: 8] : e_tx;
  always_ff @(posedge clk) begin
    if (s_v && (s_r == 4'd6) && !cm_i[0]) cm0[cm_i[11:1]] <= s_d;
    if (c_ce) cm_q[31:0] <= cm0[{c.l, c_tx[7:3]}];
  end
  always_ff @(posedge clk) begin
    if (s_v && (s_r == 4'd6) && cm_i[0]) cm1[cm_i[11:1]] <= s_d;
    if (c_ce) cm_q[63:32] <= cm1[{c.l, c_tx[7:3]}];
  end
  always_ff @(posedge clk) begin
    if (c_ce) begin
      e_v  <= c_v;
      e    <= c;
      e_b  <= c_tx[2:0];
      e_tx <= c_tx;
      e_ok <= r_blk || !(c.mob || r_cmp) || ($signed(c.z) >= $signed(z_old[{c.off[1:0], 4'b0000} +: 16]));
    end
    if (reset) e_v <= 1'b0;
  end
  logic [63:0] gc_d, gz_d, oc_d, oz_d;
  logic [7:0]  gc_b, oc_b;
  logic [3:0]  gz_b, oz_b;
  logic        oc_v, oz_v, oc_take, oz_take;
  assign pipe_quiet = !(x_v || x1_v || x2_v || x3_v || (pf_wp != pf_rp) || h_v || c_v || e_v || oc_v || oz_v);
  assign a_free     = (as == A_IDLE) && !cq_v && !l_on && down_idle;
  logic [24:0] oc_a, oz_a;
  wire         c_cf = e.last || (e.off[2:0] == 3'd7);
  wire         c_zf = e.last || (e.off[1:0] == 2'd3);
  assign       c_ce = !(e_v && ((c_cf && oc_v && !oc_take) || (c_zf && oz_v && !oz_take)));
  always_ff @(posedge clk) begin
    if (oc_take) oc_v <= 1'b0;
    if (oz_take) oz_v <= 1'b0;
    if (e_v && c_ce) begin
      gc_d[{e.off[2:0], 3'b000} +: 8]  <= e_c;
      gz_d[{e.off[1:0], 4'b0000} +: 16] <= e.z;
      gc_b[e.off[2:0]] <= e_ok;
      gz_b[e.off[1:0]] <= e_ok;
      if (c_cf) begin
        oc_v <= e_ok || (gc_b != '0);
        oc_a <= (r_blk ? r_bd : r_fb) + {10'd0, e.off[17:3]};
        oc_d <= gc_d;
        oc_d[{e.off[2:0], 3'b000} +: 8] <= e_c;
        oc_b <= gc_b | ({7'd0, e_ok} << e.off[2:0]);
        gc_b <= '0;
      end
      if (c_zf) begin
        oz_v <= !r_blk && (e_ok || (gz_b != '0));
        oz_a <= r_zb + {9'd0, e.off[17:2]};
        oz_d <= gz_d;
        oz_d[{e.off[1:0], 4'b0000} +: 16] <= e.z;
        oz_b <= gz_b | ({3'd0, e_ok} << e.off[1:0]);
        gz_b <= '0;
      end
    end
    if (reset) begin oc_v <= 1'b0; oz_v <= 1'b0; gc_b <= '0; gz_b <= '0; end
  end

  // ------------------------------------------------------------------ DDR3 requests
  wire u_free = !u_req || u_ack;
  // The monsters' ring comes last, but not for ever: the geometry unit waits for it.
  logic [2:0] mp_age;
  logic       mp_1st;
  always_ff @(posedge clk) begin
    if (!mp_v || mp_take) begin mp_age <= '0; mp_1st <= 1'b0; end
    else if (u_free) begin mp_age <= mp_age + 3'd1; if (&mp_age[1:0]) mp_1st <= 1'b1; end
  end
  wire   u_oth   = u_free && !mp_1st;
  assign zr_take = u_oth && !tr_v && zr_v;
  assign tr_take = u_oth && tr_v;
  assign oc_take = u_oth && !tr_v && !zr_v && oc_v;
  assign oz_take = u_oth && !tr_v && !zr_v && !oc_v && oz_v;
  assign cr_take = u_oth && !tr_v && !zr_v && !oc_v && !oz_v && cr_v;
  assign lr_take = u_oth && !tr_v && !zr_v && !oc_v && !oz_v && !cr_v && lr_v;
  wire   u_lst   = tr_v || zr_v || oc_v || oz_v || cr_v || lr_v;
  assign mr_take = u_oth && !u_lst && mr_v;
  assign mp_take = u_free && mp_v && (mp_1st || (!u_lst && !mr_v));
  assign u_more  = !u_free || u_lst || mr_v || mp_v;
  // whose data comes next
  (* ramstyle = "MLAB, no_rw_check" *) logic [6:0] ow_mem [0:15];
  logic [3:0]  ow_wp, ow_rp, ow_n;
  wire  [6:0]  ow = ow_mem[ow_rp];      // [6:4] 0 texture, 1 commands, 2 depth, 3 span table, 4 monsters
  wire         ow_end = u_valid && (ow_n + 4'd1 == ow[3:0]);
  assign cf_push = u_valid && (ow[6:4] == 3'b001);
  assign l_push  = u_valid && (ow[6:4] == 3'b011);
  assign rf_push = u_valid && (ow[6:4] == 3'b000);
  assign mf_push = u_valid && ow[6];
  assign zf_push = u_valid && (ow[6:4] == 3'b010);
  always_ff @(posedge clk) begin
    if (u_free) begin
      u_req   <= u_lst || mr_v || mp_v;
      u_we    <= mp_1st || !tr_v && !zr_v && (oc_v || oz_v || (!cr_v && !lr_v && !mr_v));
      u_addr  <= mp_1st ? {r_mb, mp_wp[MI-1:0], mp_h} : tr_v ? {tr_a, 2'b00} : zr_v ? zr_a : oc_v ? oc_a : oz_v ? oz_a : cr_v ? {r_ring, cr_a} : lr_v ? {r_sb, 9'd0} + {9'd0, l_i} :
                 mr_v ? {r_mb, mr_a, 1'b0} : {r_mb, mp_wp[MI-1:0], mp_h};
      u_burst <= mp_1st ? 8'd1 : tr_v ? 8'd4 : (zr_v || oc_v || oz_v) ? 8'd1 : cr_v ? {4'd0, cr_len} : (lr_v || !mr_v) ? 8'd1 : mr_2 ? 8'd4 : 8'd2;
      u_din   <= mp_1st ? (mp_h ? mp_d[127:64] : mp_d[63:0]) : oc_v ? oc_d : oz_v ? oz_d : mp_h ? mp_d[127:64] : mp_d[63:0];
      u_be    <= mp_1st ? 8'hFF : oc_v ? oc_b : !oz_v ? 8'hFF : {{2{oz_b[3]}}, {2{oz_b[2]}}, {2{oz_b[1]}}, {2{oz_b[0]}}};
    end
    if (tr_take || zr_take || cr_take || lr_take || mr_take) begin
      ow_mem[ow_wp] <= tr_v ? 7'h04 : zr_v ? 7'h21 : cr_v ? {3'b001, cr_len} : lr_v ? 7'h31 : mr_2 ? 7'h44 : 7'h42;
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
               (pf_wp != pf_rp) || h_v || c_v || e_v || oc_v || oz_v || u_req || cr_v || zr_v || l_on || (r_mgo && (m_pend || m_v)));
    if (snp_v && snp_rdy) begin
      sn_i <= sn_i + 5'd1;
      if (&sn_i) begin snp_v <= 1'b0; dirty <= 1'b0; end
    end else if (quiet && dirty && !snp_v) snp_v <= 1'b1;
    if (u_req && u_we) dirty <= 1'b1;
    busy <= s_v || !quiet || dirty || snp_v;
    if (reset) begin snp_v <= 1'b0; dirty <= 1'b0; sn_i <= '0; quiet <= 1'b0; end
  end
endmodule
