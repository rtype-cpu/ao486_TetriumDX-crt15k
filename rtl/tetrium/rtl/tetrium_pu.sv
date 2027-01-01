// SPDX-License-Identifier: GPL-3.0-or-later
// A small programmable drawing unit in the address stage: it runs a game's known drawing loops from a
// program of its own.  One row of the program = one clock: an add, a rotate + mask, a load and a store side
// by side, from different turns of the loop (modulo schedule).  Loop variables live in a rotating file, so
// the state at the start of the last turns is always there: interrupt, fault and overlap of source and
// destination all go back to a turn's start.  Loads and stores go down the CPU's own pipeline as uops
// (tetrium_agu), one a clock, and come back in order.
module tetrium_pu (
    input  logic        clk, rst, flush,
    input  logic        en,                    // the unit moves on (A2 takes its uop, the data it needs are there)
    // the instruction at A1
    input  logic        h_v,                   // first uop of an instruction, the unit may run
    input  logic [31:0] h_ip,
    input  logic        h_bj,                  // reached by a jump backward
    input  logic        wt,                    // its last run's uops are still in the pipeline
    output logic        hold,                  // A1 waits
    output logic        act,                   // the unit has uops to issue or data to take
    output logic        need_g,                // it reads register gr_n in this step
    output logic [2:0]  gr_n,
    input  logic [31:0] gr_d,
    // the step's uop: a load, a store, a register write
    output logic        l_v,
    output logic [31:0] l_a,
    output logic        l_sz, l_wr,            // l_wr: also check that it can be written (a counter in memory)
    output logic        w_v,
    output logic [31:0] w_a,
    output logic [3:0]  w_be,
    output logic [31:0] w_d,
    output logic        gw_v,
    output logic [2:0]  gw_n,
    output logic [31:0] gw_d,
    output logic        fin, fin_h, fin_f,     // the last uop; the CPU goes on at the loop's head; flags are valid
    output logic [31:0] ip_hd, ip_end,
    output logic [5:0]  fl,
    output logic        rd_v,                  // the loop's end is known: fetch may go on behind it
    input  logic [31:0] mdat,
    input  logic        flt,                   // that uop faulted
    input  logic        irq,
    // stores of the CPU
    input  logic        sn_v,
    input  logic [31:0] sn_a,
    input  logic [1:0]  sn_sz,
    // code reads
    output logic        f_req,
    output logic [31:0] f_la,
    input  logic        f_gnt, f_ack, f_flt
);
`include "tetrium_pu.svh"
`ifndef PU_FILE
`define PU_FILE "pu.txt"
`endif
  localparam int NS = 4;                       // loops known at a time
  wire fltw = flt;
  wire ev_rst = rst || flush;

  // ------------------------------------------------------------ program memory (3 blocks) and descriptors
  logic [8:0]   pc;
  logic [119:0] ur;
  (* ramstyle = "M10K, no_rw_check" *) logic [39:0] um0 [512];
  (* ramstyle = "M10K, no_rw_check" *) logic [39:0] um1 [512];
  (* ramstyle = "M10K, no_rw_check" *) logic [39:0] um2 [512];
  always_ff @(posedge clk) begin
    if (en) ur <= {um2[pc], um1[pc], um0[pc]};
  end
  uw_t u;
  assign u = uw_t'(ur[UWW-1:0]);
  // patterns: 32 bits of code, 32 bits which count ... ; descriptor of a program: rows, turns held
  (* ramstyle = "M10K, no_rw_check" *) logic [41:0] pm0 [512];
  (* ramstyle = "M10K, no_rw_check" *) logic [41:0] pm1 [512];
  logic [8:0]  fa;
  logic [41:0] fv, fm;
  always_ff @(posedge clk) begin
    fv <= pm0[fa]; fm <= pm1[fa];
  end
  // (eo: the turns' boundary, where the unit takes over, behind the code's first byte; e2: a second way in, in front of which
  //  only the first turn's store lies, ns; xo: where the loop is left to; z8: the count is a byte)
  typedef struct packed { logic [8:0] xo; logic z8, e2v; logic [3:0] e2, eo; logic [8:0] st; logic [2:0] nst; logic [8:0] dr, lp, lpe, epe; logic t8; } dsc_t;   // (stages - 1, the last one's last row)
  (* ramstyle = "MLAB" *) logic [67:0] dm [16];
  // what the BIOS would load (simulation: a file)
  logic [2:0] cm [4096];                       // {program, offset}: may a store of 1, 2, 4 bytes change the code there

  // ------------------------------------------------------------ loops known: address, length, program
  logic [31:0] sf [NS];                       // first byte,
  logic [31:0] sh [NS], se [NS];             // ways in
  logic [NS-1:0] se_v;
  logic [8:0]  sl [NS];
  logic [3:0]  sp [NS];
  logic [NS-1:0] sv, shit, swr;
  logic [11:0] co [NS];
  logic [1:0]  sn_zq;
  logic [1:0]  hs;
  // a store into a loop: into a constant that the program reads again at every start, or the loop is forgotten
  always_comb
    for (int i = 0; i < NS; i++) shit[i] = sv[i] && (h_ip == sh[i] || (se_v[i] && h_ip == se[i]));      // (next to A1's registers: from decode's next address in hardware)
  always_ff @(posedge clk) begin
    for (int i = 0; i < NS; i++) begin
      logic [31:0] d;
      d = sn_a - sf[i];
      swr[i] <= !rst && sn_v && ((d < {23'd0, sl[i]}) || (d >= 32'hFFFF_FFFD));
      co[i]  <= d[31] ? 12'hFFF : {sp[i], d[7:0]};
    end
    sn_zq <= sn_sz;
  end
  logic sw_bad;
  always_comb begin
    sw_bad = 1'b0;
    for (int i = 0; i < NS; i++) if (sv[i] && swr[i] && (co[i] == 12'hFFF || !cm[co[i]][sn_zq])) sw_bad = 1'b1;
  end
  logic fkn;
  always_comb begin
    fkn = 1'b0;
    for (int i = 0; i < NS; i++) if (sv[i] && h_ip == sf[i]) fkn = 1'b1;
  end
  wire sn_wait = sn_v || sw_bad;

  // ------------------------------------------------------------ finder: reads the code at a jump's target (once), A1 waits
  typedef enum logic [2:0] { F_IDLE, F_HEAD, F_HW, F_CMP, F_RD, F_END } fst_t;
  fst_t        fs;
  logic [31:0] ft, fd;
  logic [6:0]  fn;
  logic [3:0]  fprog;
  logic [1:0]  fslot;
  logic [255:0] fmiss;                          // targets looked at in vain (a hash), forgotten from time to time
  logic [21:0] fage;
  wire  [7:0]  fh = h_ip[7:0] ^ h_ip[15:8];
  wire         fgo = h_v && h_bj && (fs == F_IDLE) && !(|shit) && !fkn && !fmiss[fh] && !busy_i && !sn_wait;
  logic        fw;                              // a read is under way
  logic        busy_i;
  assign f_req = (fs == F_HEAD || fs == F_RD) && !fw;
  assign f_la  = ft + {23'd0, fn, 2'b00};
  always_ff @(posedge clk) begin
    fage <= fage + 22'd1;
    if (rst) begin fs <= F_IDLE; sv <= '0; fslot <= '0; fmiss <= '0; fw <= 1'b0; fage <= '0; end
    else begin
      if (&fage) fmiss <= '0;
      for (int i = 0; i < NS; i++) if (swr[i] && (co[i] == 12'hFFF || !cm[co[i]][sn_zq])) begin sv[i] <= 1'b0; fmiss[sf[i][7:0] ^ sf[i][15:8]] <= 1'b0; end
      if (f_gnt) fw <= 1'b1; else if (f_ack) fw <= 1'b0;
      case (fs)
        F_IDLE: if (fgo) begin ft <= h_ip; fa <= 9'd0; fprog <= '0; fn <= '0; fs <= F_HEAD; end
        F_HEAD: if (f_ack) begin fd <= mdat; fs <= f_flt ? F_IDLE : F_HW; end
        F_HW:   begin fa <= fa + 9'd1; fs <= F_CMP; end
        F_CMP: begin                            // heads of the programs, one a clock: entries 0 to 15 {first row of its pattern}
          fa <= fa + 9'd1; fprog <= fprog + 4'd1;
          if (((fd ^ fv[31:0]) & fm[31:0]) == 32'd0) begin fa <= fv[40:32]; fprog <= fprog; fs <= F_RD; end
          else if (fprog == 4'd15) begin fmiss[ft[7:0] ^ ft[15:8]] <= 1'b1; fs <= F_IDLE; end
        end
        F_RD: if (f_ack) begin                  // one dword at a time (rare: once per loop and start of the game)
          fn <= fn + 7'd1; fa <= fa + 9'd1;
          if (f_flt || ((mdat ^ fv[31:0]) & fm[31:0]) != 32'd0) begin fmiss[ft[7:0] ^ ft[15:8]] <= 1'b1; fs <= F_IDLE; end
          else if (fm[32]) fs <= F_END;
        end
        default: begin
          fs <= F_IDLE;
          sf[fslot] <= ft; sh[fslot] <= ft + {28'd0, fdsc.eo}; se[fslot] <= ft + {28'd0, fdsc.e2}; se_v[fslot] <= fdsc.e2v; sl[fslot] <= {fn, 2'b00} - {7'd0, fm_l}; sp[fslot] <= fprog; sv[fslot] <= 1'b1; fslot <= fslot + 2'd1;
        end
      endcase
      if (flush) begin fs <= F_IDLE; fw <= 1'b0; end
    end
  end
  dsc_t        fdsc;
  assign       fdsc = dsc_t'(dm[fprog]);
  logic [1:0] fm_l;                             // bytes of the last dword behind the loop's end
  always_ff @(posedge clk) if (fs == F_RD && f_ack) fm_l <= fm[34:33];

  // ------------------------------------------------------------ sequencer
  typedef enum logic [1:0] { Q_IDLE, Q_PRO, Q_LOOP, Q_EPI } qst_t;
  qst_t        qs, qs1, qs2;
  dsc_t        dsc;
  logic [3:0]  it, it1, last;
  logic [5:0]  tv, tv1;                         // which stages hold a turn
  logic        stop, stop_i, nomore, hh, skip;
  logic [31:0] hd;                              // the loop's head
  logic        past;                            // turn 0 can no longer be taken back
  logic [2:0]  hc;
  wire         sure = past || last[3:1] != 3'd0 || hc[2];
  logic [2:0]  ec;                              // clocks since the loop: no end before its last store is through
  logic        take, own, hv_, fin_i, dn;
  logic [31:0] hb, he;                          // the code's first byte, the address entered at
  logic        ns;                              // entered behind turn 0's store
  logic        ab;
  assign       hs   = shit[0] ? 2'd0 : shit[1] ? 2'd1 : shit[2] ? 2'd2 : 2'd3;
  assign       hv_  = h_v && |shit && !irq && !skip && fs == F_IDLE && !own;
  assign       take = hv_ && !sn_wait && !act && !wt;
  assign       hold = own || hv_ || fgo || fs != F_IDLE;
  assign       ip_hd = ab ? he : hd;
  assign       ip_end = hb + {23'd0, dsc.xo};
  dsc_t        tdsc;
  assign       tdsc = dsc_t'(dm[sp[hs]]);
  wire         wrap = (pc == dsc.lpe);
  assign       busy_i = (qs != Q_IDLE) || qs1 != Q_IDLE || qs2 != Q_IDLE || fin_i || fin;
  assign       act = busy_i;
  logic        ev_stop, ev_kill;                // from the execute step: this turn is the last / was not to start
  logic [3:0]  ev_t;
  wire  [3:0]  ev_l = ev_kill ? ev_t - 4'd1 : ev_t;
  logic [5:0]  tvm;
  assign tvm = 6'((7'd2 << dsc.nst) - 7'd1);
  logic        ev_abort;                        // a fault before the loop: nothing has changed, the CPU goes on alone
  always_ff @(posedge clk) begin
    if (ev_rst) begin qs <= Q_IDLE; qs1 <= Q_IDLE; qs2 <= Q_IDLE; stop <= 1'b0; fin_i <= 1'b0; fin <= 1'b0; own <= 1'b0; rd_v <= 1'b0; tv <= '0; end
    else if (take) begin
      own <= 1'b1; qs <= Q_PRO; past <= 1'b0; hc <= '0; dsc <= tdsc; pc <= tdsc.st; hd <= sh[hs]; hb <= sf[hs]; he <= h_ip; ns <= (h_ip != sh[hs]); ab <= 1'b0; it <= 4'd15; stop <= 1'b0; nomore <= 1'b0; hh <= 1'b0; tv <= '0;
    end
    else if (en && busy_i) begin
      qs1 <= ev_abort ? Q_IDLE : qs; qs2 <= ev_abort ? Q_IDLE : qs1; fin_i <= 1'b0; fin <= fin_i; if (fin) own <= 1'b0; rd_v <= 1'b0;
      case (qs)
        Q_IDLE: ;
        Q_PRO: begin
          pc <= pc + 9'd1;
          if (pc + 9'd1 == dsc.lp) begin qs <= Q_LOOP; it <= 4'd0; tv <= 6'd1; end
        end
        Q_LOOP: begin
          pc <= wrap ? dsc.lp : pc + 9'd1; if (it[3]) past <= 1'b1;
          if (wrap) begin
            it <= it + 4'd1; tv <= {tv[4:0], !stop && !irq} & tvm;
            if (irq && !stop) begin stop <= 1'b1; last <= it; hh <= 1'b1; end
          end
          // the last turn's last row, and nobody behind it
          if (stop && !ev_kill && sure && pc == dsc.dr && tv == 6'(6'd1 << dsc.nst)) begin qs <= Q_EPI; pc <= dsc.lpe + 9'd1; it <= last; tv <= '0; end
          if (stop && !ev_kill && tv == '0 && !hc[2]) hc <= hc + 3'd1;
          if (stop && !ev_kill && sure && tv == '0) begin qs <= Q_EPI; pc <= dsc.lpe + 9'd1; it <= last; end
        end
        default: begin
          if (pc != dsc.epe) pc <= pc + 9'd1;
          if (!ec[2]) ec <= ec + 3'd1;
          if (pc == dsc.epe && ec[2]) begin qs <= Q_IDLE; fin_i <= 1'b1; fin_h <= hh; fin_f <= 1'b1; skip <= hh; end
        end
      endcase
      // turns that should not have started
      if (ev_stop || ev_kill) begin
        if (qs == Q_LOOP && wrap) tv <= {tv[4:0], 1'b0} & ~6'((7'd1 << 3'(it + 4'd1 - ev_l)) - 7'd1) & tvm;
        else tv <= tv & ~6'((7'd1 << 3'(it - ev_l)) - 7'd1);
      end
      if (ev_stop) begin stop <= 1'b1; last <= ev_t; hh <= 1'b0; rd_v <= 1'b1; end
      if (ev_abort) begin qs <= Q_IDLE; fin_i <= 1'b1; fin_h <= 1'b1; fin_f <= 1'b0; ab <= 1'b1; skip <= 1'b1; end
      if (qs != Q_EPI) ec <= '0;
      if (ev_kill && qs == Q_EPI) begin qs <= Q_EPI; pc <= dsc.lpe + 9'd1; it <= ev_t - 4'd1; fin_i <= 1'b0; ec <= '0; end
      if (ev_kill) begin stop <= 1'b1; last <= ev_t - 4'd1; hh <= 1'b1; skip <= 1'b1; rd_v <= 1'b0; end
    end
    else rd_v <= 1'b0;
    if (h_v && !own && !(|shit)) skip <= 1'b0;
    if (rst) skip <= 1'b0;
  end

  // ------------------------------------------------------------ register addresses (read step)
  function automatic logic [4:0] ra(input logic [3:0] t, input logic [2:0] n, input logic t8);
    return t8 ? {t[2:0], n[1:0]} : {t[1:0], n};
  endfunction
  uw_t         x;
  logic [4:0]  xa_r, xa_w, xa_b, xs_r, xs_w, xl_r, xl_w, xl_t, xw_r, xw_b;
  logic [3:0]  xa_t, xl_tn, xw_tn;
  logic        xav, xsv, xlv, xwv;
  // a turn after the last one does nothing any more
  function automatic logic ok(input logic [3:0] t); logic [3:0] d; d = t - last; return !stop || d[3] || d == 4'd0; endfunction
  always_ff @(posedge clk) begin
    if (en) begin
      logic lp;
      it1 <= it; tv1 <= tv; x <= u;
      lp = (qs1 == Q_LOOP);
      xa_r <= ra(it1 - u.a_o, u.a_n, dsc.t8); xa_w <= ra(4'(it1 - 4'(u.a_s)), u.a_d, dsc.t8); xa_b <= ra(it1 - u.a_bo, u.a_bn, dsc.t8); xa_t <= 4'(it1 - 4'(u.a_s));
      xs_r <= ra(it1 - u.s_o, u.s_n, dsc.t8); xs_w <= ra(it1 - u.s_s, u.s_d, dsc.t8);
      xl_r <= ra(it1 - u.l_o, u.l_n, dsc.t8); xl_w <= ra(it1 - u.l_s, u.l_d, dsc.t8); xl_t <= ra(it1 - u.l_to, u.l_tn, dsc.t8); xl_tn <= it1 - u.l_s;
      xw_r <= ra(it1 - u.w_o, u.w_n, dsc.t8); xw_b <= ra(4'(it1 - 4'(u.w_s)) - 4'(u.w_b1), u.w_bn, dsc.t8); xw_tn <= it1 - u.w_s;
      xav <= u.a_v && (lp ? tv1[u.a_s] : qs1 != Q_IDLE);
      xsv <= u.s_v && (lp ? tv1[u.s_s] : qs1 != Q_IDLE);
      xlv <= u.l_v && (lp ? tv1[u.l_s] : qs1 != Q_IDLE);
      xwv <= u.w_v && (lp ? tv1[u.w_s] : qs1 != Q_IDLE);
    end
    if (ev_rst || (en && ev_abort)) begin xav <= 1'b0; xsv <= 1'b0; xlv <= 1'b0; xwv <= 1'b0; end
  end
  wire xlp = (qs2 == Q_LOOP);

  // ------------------------------------------------------------ banks: V variables, K constants, X indexes, B bytes, R counts
  (* ramstyle = "MLAB" *) logic [31:0] va [32];
  (* ramstyle = "MLAB" *) logic [31:0] vs [32];
  (* ramstyle = "MLAB" *) logic [31:0] vl [32];
  (* ramstyle = "MLAB" *) logic [31:0] vw [32];
  (* ramstyle = "MLAB" *) logic [3:0][7:0] ka [32];
  (* ramstyle = "MLAB" *) logic [3:0][7:0] ks [32];
  (* ramstyle = "MLAB" *) logic [3:0][7:0] kl [32];
  (* ramstyle = "MLAB" *) logic [3:0][7:0] kw [32];
  (* ramstyle = "MLAB" *) logic [31:0] xm [32];
  (* ramstyle = "MLAB" *) logic [8:0]  bt [32];
  (* ramstyle = "MLAB" *) logic [7:0]  ba [32];
  (* ramstyle = "MLAB" *) logic [8:0]  bw0 [32];
  (* ramstyle = "MLAB" *) logic [8:0]  bw1 [32];
  (* ramstyle = "MLAB" *) logic [8:0]  bw2 [32];
  (* ramstyle = "MLAB" *) logic [8:0]  bw3 [32];
  (* ramstyle = "MLAB" *) logic [4:0]  rm [8];

  // ------------------------------------------------------------ add
  logic [31:0] ar, a_a, a_b, a_y;
  logic        ar_v;                          // the add one clock ago was of a turn that exists
  logic        cy, a_c, a_c0;
  logic [16:0] a_lo;
  logic [16:0] a_hi;
  always_comb begin
    a_a = (x.a_fw && ar_v) ? ar : va[xa_r];
    if (x.a_z) a_a = '0;
    if (x.a_dk && x.a_bf) a_a[7:0] = 8'd0;
    a_b = ka[x.a_sel ? {x.a_k[4:1], cy} : x.a_k];
    if (x.a_x)  a_b = {gr_d[31:8], gr_d[7:0] & {8{!x.a_bf}}};
    if (x.a_t8) a_b[7:0] = (x.a_bf && lq2.v) ? mdat[7:0] : ba[xa_b];
    a_b ^= {32{x.a_sub}};
    a_lo = {1'b0, a_a[15:0]} + {1'b0, a_b[15:0]} + 17'(x.a_ci ? cy ^ x.a_sub : x.a_sub);
    a_hi = {1'b0, a_a[31:16]} + {1'b0, a_b[31:16]} + 17'(a_lo[16]);
    a_y  = {x.a_h ? a_a[31:16] : a_hi[15:0], a_lo[15:0]};
    a_c  = (x.a_h ? a_lo[16] : a_hi[16]) ^ x.a_sub;
  end
  assign gr_n = x.a_k[2:0];
  assign need_g = xav && x.a_x;
  assign ev_t = (flt_k || alias_k) ? k_t : es_t;
  logic        es_v, es_c, es_nc, es_z, es_x;   // the add of the clock before could be the last turn's
  logic [3:0]  es_t;
  always_ff @(posedge clk) begin
    if (en) begin es_v <= xlp && xav && x.a_t != 2'd0; es_z <= x.a_t == 2'd2; es_c <= x.a_t == 2'd1; es_nc <= x.a_t == 2'd3; es_x <= a_c; es_t <= xa_t; end
    if (ev_rst || (en && ev_abort)) es_v <= 1'b0;
  end
  logic        flt_k, alias_k;
  logic [3:0]  k_t;
  // (carry: stop on no more carry .. by the program: 1 carry, 2 zero, 3 no carry)
  assign ev_stop = es_v && ok(es_t) && ((es_c && es_x) || (es_z && (ar[7:0] == 8'd0) && (dsc.z8 || ar[31:8] == 24'd0)) || (es_nc && !es_x)) && !ev_kill;
  wire   awr = xav && en;
  always_ff @(posedge clk) begin
    if (en) ar_v <= xav && (xlp || qs1 != Q_LOOP);
    if (awr) begin ar <= a_y; if (x.a_cw && (!xlp || ok(xa_t))) cy <= a_c; end
    if (awr && !x.a_dk && !(!xlp && x.a_t == 2'd1)) begin va[xa_w] <= a_y; vs[xa_w] <= a_y; vl[xa_w] <= a_y; vw[xa_w] <= a_y; end
    if (awr && xlp && ok(xa_t) && x.a_t != 2'd0)
      fl <= {(a_a[31] ^ a_y[31]) & (a_b[31] ^ a_y[31]), a_y[31], a_y == 32'd0, a_a[4] ^ a_b[4] ^ a_y[4] ^ (x.a_sub || x.a_t == 2'd2), ~^a_y[7:0], a_c && x.a_t != 2'd2};   // (DEC: the addition before it does not carry)
  end

  // ------------------------------------------------------------ rotate, mask, add the piece before
  logic [31:0] sr, s_a, s_m, s_y;
  logic [4:0]  s_n;
  always_comb begin
    s_a = (x.s_fw && ar_v) ? ar : vs[xs_r];
    s_n = rm[x.s_r];
    s_m = x.s_km ? ks[x.s_k] : '1;
    if (x.s_shr) s_m &= 32'hFFFF_FFFF >> s_n;
    s_y = (32'({s_a, s_a} >> s_n) & s_m) + (x.s_acc ? sr : 32'd0);
  end
  always_ff @(posedge clk) if (xsv && en) begin sr <= s_y; xm[xs_w] <= s_y; end

  // ------------------------------------------------------------ load address
  logic [31:0] l_x, l_y;
  logic [8:0]  l_t;
  always_comb begin
    case (x.l_b)
      2'd0:    l_x = '0;
      2'd1:    l_x = x.l_fw ? sr : xm[xl_r];
      2'd2:    l_x = (x.l_fw && ar_v) ? ar : vl[xl_r];
      default: l_x = hb;
    endcase
    l_t = (x.l_tf && !xlp) ? {1'b1, w_b[35], w_b[26], w_b[17], w_b[8], 4'd0} :   // (behind the loop: which pixels were drawn)
          x.l_tf ? {mdat[7:0] != 8'hFF, mdat[7:0]} : bt[xl_t];
    if (x.l_te) l_x[7:0] = l_t[7:0];
    l_y = l_x + ((x.l_b == 2'd3) ? {24'd0, x.l_tn, x.l_k} : kl[x.l_k]);
  end
  // the load's way to its data
  typedef struct packed { logic v, lp; logic [3:0] t; logic [4:0] d; logic [1:0] ln; logic sz, dk, dr, ne; } lq_t;
  lq_t lq0, lq1, lq2;
  logic       wq0, wq1, wq2;
  logic [3:0] wt0, wt1, wt2;
  always_ff @(posedge clk) begin
    if (en) begin
      l_aq <= l_y;
      lq0 <= '{v: xlv && !(x.l_gw && !x.l_dk) && (!xlp || ok(xl_tn)), lp: xlp, t: xl_tn, d: x.l_dk ? (x.l_dk && x.l_gw) ? {2'd0, x.l_d} : {x.l_ln[1] & x.l_sz, x.l_ln[0] & x.l_sz, x.l_d} : xl_w, ln: x.l_ln, sz: x.l_sz, dk: x.l_dk, dr: (x.l_dk && x.l_gw), ne: l_t[8]};
      lq1 <= lq0; lq2 <= lq1;
    end
    if (ev_rst || (en && ev_abort)) begin lq0.v <= 1'b0; lq1.v <= 1'b0; lq2.v <= 1'b0; end
  end
  logic [31:0] l_aq;
  assign l_v  = xlv && !(x.l_gw && !x.l_dk) && (!xlp || ok(xl_tn)) && !ev_abort;
  assign l_a  = l_y;
  assign l_sz = x.l_sz;
  assign l_wr = !xlp && x.l_b == 2'd0;
  assign gw_v = xlv && x.l_gw && !x.l_dk && !ev_abort;
  assign gw_n = x.l_d;
  assign gw_d = (x.l_b == 2'd3) ? {w_b[34:27], w_b[25:18], w_b[16:9], w_b[7:0]} : l_y;
  // constants: a dword, or a byte into one of four lanes; from a register (a_dk)
  wire        kmw = en && lq2.v && lq2.dk && !lq2.dr;
  wire        kaw = awr && x.a_dk;
  wire [3:0]  kbe = (kaw || lq2.sz || lq2.ln == 2'd3) ? 4'hF : 4'(4'd1 << lq2.ln);
  wire [4:0]  kwa = kaw ? {x.a_k[4:3], x.a_d} : lq2.d;
  wire [31:0] kwd = kaw ? a_y : lq2.sz ? mdat : (lq2.ln == 2'd3) ? {{24{mdat[7]}}, mdat[7:0]} : {4{mdat[7:0]}};
  always_ff @(posedge clk) begin
    for (int i = 0; i < 4; i++) if ((kmw || kaw) && kbe[i]) begin ka[kwa][i] <= kwd[i*8 +: 8]; ks[kwa][i] <= kwd[i*8 +: 8]; kl[kwa][i] <= kwd[i*8 +: 8]; kw[kwa][i] <= kwd[i*8 +: 8]; end
    if (en && lq2.v && lq2.dk && lq2.dr) rm[lq2.d[2:0]] <= lq2.ln[0] ? -mdat[4:0] : mdat[4:0];
  end
  // bytes: of a load, or of a register before the loop (a_x with a_dk = 0 and a_t = 1: B too)
  wire        bmw = en && lq2.v && !lq2.dk;
  wire        baw = awr && !xlp && x.a_t == 2'd1;
  wire [4:0]  bwa = baw ? xa_w : lq2.d;
  wire [3:0]  bbe = baw ? 4'hF : 4'(4'd1 << lq2.ln);
  wire [31:0] bwd = baw ? a_y : {4{mdat[7:0]}};
  always_ff @(posedge clk) if (bmw || baw) begin
    if (bbe[0]) begin bt[bwa] <= {mdat[7:0] != 8'hFF, bwd[7:0]}; ba[bwa] <= bwd[7:0]; end
    if (bbe[0]) bw0[bwa] <= {baw || lq2.ne, bwd[0 +: 8]};
    if (bbe[1]) bw1[bwa] <= {baw || lq2.ne, bwd[8 +: 8]};
    if (bbe[2]) bw2[bwa] <= {baw || lq2.ne, bwd[16 +: 8]};
    if (bbe[3]) bw3[bwa] <= {baw || lq2.ne, bwd[24 +: 8]};
  end

  // ------------------------------------------------------------ store; the pages of the stores still to come
  logic [31:0] w_x, w_y;
  logic [35:0] w_b;
  logic [19:0] pg [4];
  logic [3:0]  pgv;
  always_comb begin
    w_x = (x.w_fw && ar_v) ? ar : vw[xw_r];
    if (x.w_o == 3'd7) w_x = '0;
    w_y = w_x + kw[x.w_k];
    w_b = {bw3[xw_b], bw2[xw_b], bw1[xw_b], bw0[xw_b]};
  end
  wire wok = xwv && (!xlp || ok(xw_tn)) && !(ns && xlp && !past && xw_tn == 4'd0);
  always_ff @(posedge clk) begin
    if (en) begin
      if (wok && (x.w_sz == 2'd3)) begin pg[xw_tn[1:0]] <= w_y[31:12]; pgv[xw_tn[1:0]] <= 1'b1; end
      if (!xlp) pgv <= '0;
      wq0 <= w_v && xlp; wq1 <= wq0; wq2 <= wq1; wt0 <= xw_tn; wt1 <= wt0; wt2 <= wt1;
    end
    if (ev_rst || (en && ev_abort)) begin wq0 <= 1'b0; wq1 <= 1'b0; wq2 <= 1'b0; end
  end
  assign w_v  = wok && !(x.w_sz == 2'd3) && |w_be && !ev_abort;
  assign w_a  = w_y;
  assign w_d  = x.w_sr ? sr : {w_b[34:27], w_b[25:18], w_b[16:9], w_b[7:0]};
  assign w_be = (x.w_sz == 2'd0) ? 4'b0001 : (x.w_sz == 2'd1) ? 4'b0011 : x.w_m ? {w_b[35], w_b[26], w_b[17], w_b[8]} : 4'b1111;
  // a load from a page that is being drawn on: no overlapping turns here, the CPU goes on alone
  logic al_q;
  logic [3:0] al_t;
  always_ff @(posedge clk) begin
    if (en) begin
      al_q <= lq0.v && lq0.lp && ((pgv[0] && l_aq[31:12] == pg[0]) || (pgv[1] && l_aq[31:12] == pg[1]) || (pgv[2] && l_aq[31:12] == pg[2]) || (pgv[3] && l_aq[31:12] == pg[3]));
      al_t <= lq0.t;
    end
    if (ev_rst) al_q <= 1'b0;
  end
  wire   flt_w   = fltw && wq2 && ok(wt2);
  assign flt_k   = flt_w || (flt && lq2.v && lq2.lp && ok(lq2.t));
  assign alias_k = al_q && ok(al_t);
  assign k_t     = flt_w ? wt2 : flt_k ? lq2.t : al_t;
  assign ev_abort = ((flt && lq2.v && !lq2.lp && (qs == Q_PRO || qs == Q_LOOP)) || (ev_kill && !past && ev_t == 4'd0));
  assign ev_kill = (qs == Q_LOOP || qs == Q_EPI) && (flt_k || alias_k);   // also just behind the loop: the last turn's store may still fault
`ifdef SIM
  initial begin
    int fh, s_, a_, n_; logic [71:0] d_; string fnm;
    for (int i = 0; i < 512; i++) begin um0[i] = '0; um1[i] = '0; um2[i] = '0; pm0[i] = '1; pm1[i] = '1; end
    for (int i = 0; i < 16; i++) dm[i] = '0;
    for (int i = 0; i < 4096; i++) cm[i] = '0;
    if (!$value$plusargs("pu=%s", fnm)) fnm = `PU_FILE;
    fh = $fopen(fnm, "r");
    if (fh != 0) begin
      forever begin
        n_ = $fscanf(fh, "%d %d %h", s_, a_, d_); if (n_ != 3) break;
        case (s_)
          0: um0[a_] = d_[39:0]; 1: um1[a_] = d_[39:0]; 2: um2[a_] = d_[39:0]; 3: pm0[a_] = d_[41:0]; 4: pm1[a_] = d_[41:0];
          5: dm[a_] = d_[67:0]; 6: cm[a_] = d_[2:0];
          default: if (a_ >= 32) rm[a_ - 32] = d_[4:0]; else begin ka[a_] = d_[31:0]; ks[a_] = d_[31:0]; kl[a_] = d_[31:0]; kw[a_] = d_[31:0]; end
        endcase
      end
      $fclose(fh);
    end
  end
`endif
endmodule
