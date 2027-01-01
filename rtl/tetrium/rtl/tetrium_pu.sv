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
    input  logic        h_v,                   // there is one
    input  logic        h_ok,                  // its first uop, and the unit may run (registers)
    input  logic        h_hint,                // its low address bits are those of a known loop's way in (from decode)
    input  logic        h_adv,                 // it moves on
    input  logic [31:0] h_ip, h_pv,            // its address, the one before it
    input  logic        h_ij,                  // reached by a jump to a computed address
    input  logic        inv,                   // memory written from outside, other pages: forget all loops
    output logic [7:0][11:0] hl,               // the ways in, for decode's hint
    output logic [7:0]  hlv,
    input  logic        wt,                    // its last run's uops are still in the pipeline
    output logic        hold,                  // A1 waits
    output logic        act,                   // the unit has uops to issue or data to take
    output logic        need_g,                // it reads register gr_n in this step (and uses it in the next)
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
    output logic        fin_r,                 // ... which isn't where it came in
    output logic [31:0] ip_hd, ip_end,
    output logic [5:0]  fl,
    output logic        rd_v,                  // the loop's end is known: fetch may go on behind it
    input  logic [31:0] mdat,
    input  logic        flt,                   // that uop faulted
    input  logic        irq,
    // stores of the CPU: one to come (sn_b), one at this linear address; base: that of all segments
    input  logic        sn_b, sn_v,
    input  logic [31:0] base,
    input  logic [31:0] sn_a,
    input  logic [1:0]  sn_sz,
    // code reads
    output logic        f_req,
    output logic [31:0] f_la,
    input  logic        f_gnt, f_ack, f_flt
);
`include "tetrium_pu.svh"
`ifndef PU_UM_FILE
`define PU_UM_FILE "pu_um.hex"
`define PU_PM_FILE "pu_pm.hex"
`define PU_CM_FILE "pu_cm.hex"
`endif
  localparam int NS = 4;                       // loops known at a time
  typedef struct packed { logic [7:0] jo; logic un; logic [4:0] tl; logic [15:0] us; logic [16:0] ub; logic [8:0] mb; logic [8:0] xo; logic z8, e2v; logic [3:0] e2, eo; logic [8:0] st; logic [2:0] nst; logic [8:0] dr, lp, lpe, epe; logic t8; } dsc_t;   // (stages - 1, the last one's last row)
  typedef enum logic [3:0] { F_IDLE, F_ARM, F_HEAD, F_HW, F_CMP, F_RD, F_JT, F_JC, F_END, F_UD, F_UN, F_UX, F_UY, F_W0 } fst_t;
  typedef enum logic [1:0] { Q_IDLE, Q_PRO, Q_LOOP, Q_EPI } qst_t;
  typedef struct packed { logic v, lp; logic [3:0] t; logic [4:0] d; logic [1:0] ln; logic sz, dk, dr, ne, ck, dd, cz; } lq_t;
  // (names used before the place they belong to)
  logic [3:0] fprog;
  logic [3:0] sp [NS];
  logic skip;
  fst_t fs;
  logic busy_i;
  dsc_t fdsc;
  logic ftj;
  logic own;
  logic [1:0] fm_l;
  logic take;
  logic [31:0] a_y;
  logic [31:0] s_y;
  logic cy;
  logic  k_we;
  logic [3:0] kbe;
  logic [4:0] kwa;
  logic [31:0] kwd;
  logic  b_we;
  logic [3:0] bbe;
  logic [4:0] bwa;
  logic [31:0] bwd;
  logic  baw, bas;
  lq_t lq3;
  logic flt_k;
  logic alias_k;
  logic [3:0] k_t;
  logic [3:0] es_t;
  logic [31:0] l_aq;
  logic [1:0] hs;
  wire fltw = flt;
  wire ev_rst = rst || flush;
  logic irq_q;
  always_ff @(posedge clk) irq_q <= irq;

  // ------------------------------------------------------------ program memory (3 blocks) and descriptors
  logic [8:0]   pc;
  logic [119:0] ur;
  tetrium_rom #(.AW(9), .DW(120), .FILE(`PU_UM_FILE)) u_um (.clk, .re(en), .addr(pc), .q(ur));
  uw_t u;
  assign u = uw_t'(ur[UWW-1:0]);
  // patterns: 32 bits of code, 32 bits which count ... ; descriptor of a program: rows, turns held
  // Its last rows: descriptors and fixed constants, copied to the small memories after a reset
  logic [8:0]  fa;
  logic [41:0] fv, fm;
  logic        bt_r, bt_q;                     // after a reset: copying
  logic [6:0]  bt_n, bt_a;
  tetrium_rom #(.AW(9), .DW(84), .FILE(`PU_PM_FILE)) u_pm (.clk, .re(1'b1), .addr(bt_r ? {3'b111, bt_n[5:0]} : fa), .q({fm, fv}));
  always_ff @(posedge clk) begin
    if (rst) begin bt_r <= 1'b1; bt_n <= '0; end
    else if (bt_r) begin bt_n <= bt_n + 7'd1; if (&bt_n[5:0]) bt_r <= 1'b0; end
    bt_q <= bt_r && !rst; bt_a <= bt_n;
  end
  // (eo: the turns' boundary, where the unit takes over, behind the code's first byte; e2: a second way in, in front of which
  //  only the first turn's store lies, ns; xo: where the loop is left to; z8: the count is a byte)
  // (jo: where the code holds the address of its table of endings, which lies 192 bytes behind its start; 0: no such table)
  // (un: unrolled code, entered by a computed jump at the copy which draws the first pixel, and left behind the last one.  tl: a
  //  copy's length up to its store's ModRM byte; the stores' offsets go down by us, or up by ub where that would be below zero, the
  //  last copy's is zero; mb: bytes in front of the end from which on the unit isn't worth it)
  logic [83:0] bt_d;
  always_ff @(posedge clk) begin
    if (bt_q && !bt_a[0]) bt_d <= {fm, fv};
  end
  wire         bt_w = bt_q && !bt_a[5] && bt_a[0];
  logic [123:0] dm_q, dq_q;                    // (the finder's copy, the sequencer's)
  tetrium_mlab #(.AW(4), .DW(124)) u_dm (.clk, .we(bt_w), .waddr(bt_a[4:1]), .wdata({fv[39:0], bt_d}), .raddr(fprog), .rdata(dm_q));
  tetrium_mlab #(.AW(4), .DW(124)) u_dq (.clk, .we(bt_w), .waddr(bt_a[4:1]), .wdata({fv[39:0], bt_d}), .raddr(sp[hs]), .rdata(dq_q));
  wire bt_k = bt_q && bt_a[5];                 // a constant: its number, value; a rotate count

  // ------------------------------------------------------------ loops known: address, length, program
  logic [31:0] sf [NS];                       // first byte,
  logic [31:0] sh [NS], se [NS];             // ways in
  logic [NS-1:0] se_v;
  logic [15:0] sl [NS];
  logic [31:0] su [NS], sx [NS];             // unrolled code: entries in front of su only; its end
  logic [15:0] sd [NS];                       // ... its first copy's offset
  logic [NS-1:0] sun;

  logic [NS-1:0] sv, shit, swr, hit_q, hit;
  logic [11:0] co [NS];
  logic [1:0]  sn_zq, sq_z;
  logic        sq_v;
  logic [31:0] sq_a;

  // a store into a loop: into a constant that the program reads again at every start, or the loop is forgotten
  always_comb
    for (int i = 0; i < NS; i++) shit[i] = sv[i] && (sun[i] ? h_ij && (h_ip >= sf[i]) && (h_ip < su[i]) : (h_ip == sh[i] || (se_v[i] && h_ip == se[i])));
  always_ff @(posedge clk) begin
    for (int i = 0; i < NS; i++) begin
      logic [31:0] d;
      d = sq_a - sf[i];
      swr[i] <= !rst && sq_v && ((d < {16'd0, sl[i]}) || (d >= 32'hFFFF_FFFD));
      co[i]  <= (d[31] || sun[i]) ? 12'hFFF : {sp[i], d[7:0]};
    end
    sn_zq <= sq_z;
    sq_v <= sn_v && !rst; sq_a <= sn_a - base; sq_z <= sn_sz;
  end
  // ... its offset looked up: how long a store may be there
  logic        c2_v, c2_x;
  logic [NS-1:0] c2_i, swh;
  logic [1:0]  c2_z, cmq;
  logic [11:0] cma;
  assign swh = swr & sv;
  always_comb begin
    cma = '0;
    for (int i = 0; i < NS; i++) if (swh[i]) cma |= co[i];
  end
  tetrium_rom #(.AW(12), .DW(2), .FILE(`PU_CM_FILE)) u_cm (.clk, .re(1'b1), .addr(cma), .q(cmq));   // {program, offset}: 0 none, 1, 2, 4 bytes
  always_ff @(posedge clk) begin
    c2_v <= !rst && |swh; c2_i <= swh; c2_z <= sn_zq;
    c2_x <= (&cma) || (swh & (swh - NS'(1))) != '0;
  end
  wire sw_bad  = c2_v && (c2_x || cmq <= c2_z);
  wire sn_wait = sn_b || sn_v || sq_v || |swh || c2_v;
  // A1's instruction: with the hint it waits for a clock, in which its whole address is compared
  logic        ckd, anyu;
  wire         look = h_ok && (h_hint || (h_ij && anyu)) && !skip && !irq_q;
  assign       hit = hit_q & sv;
  always_ff @(posedge clk) begin
    anyu <= |(sv & sun);
    if (rst || flush || !h_v || h_adv || fs != F_IDLE) ckd <= 1'b0;
    else if (look && !ckd) begin ckd <= 1'b1; hit_q <= shit; end
  end
  always_comb
    for (int i = 0; i < NS; i++) begin
      hl[2*i]  = sh[i][11:0]; hlv[2*i]  = sv[i] && !sun[i];
      hl[2*i+1] = se[i][11:0]; hlv[2*i+1] = sv[i] && !sun[i] && se_v[i];
    end

  // ------------------------------------------------------------ finder: reads the code at a jump's target (once)

  logic [31:0] ft, fd;
  logic [6:0]  fn;

  logic [1:0]  fslot;
  // targets looked at in vain: {age, address}, forgotten from time to time
  logic [27:0] fmq;
  logic [25:0] fage;
  logic        fno, fnq;                        // in vain
  // The instructions that leave A1, in three steps: reached by a jump backward?  that target already once?  known?
  logic        q1_v, q1_bj, q1_ij, q2_v, q2_ij;
  logic [31:0] q1_ip, q2_ip;
  logic [31:0] bjl;                             // the last jump backward's target: a loop comes there twice
  wire  [31:0] back = h_pv - h_ip;
  wire  [7:0]  fh = h_ip[7:0] ^ h_ip[15:8];
  logic        fkn;
  always_comb begin
    fkn = 1'b0;
    for (int i = 0; i < NS; i++) if (sv[i] && (q1_ip == sf[i] || (sun[i] && q1_ip >= sf[i] && q1_ip < sx[i]))) fkn = 1'b1;
  end
  always_ff @(posedge clk) begin
    q1_v  <= h_v && h_ok && h_adv && !bt_r && !rst; q1_ip <= h_ip; q1_ij <= h_ij;
    q1_bj <= (back[31:9] == 23'd0) && (back[8:0] != 9'd0) && !h_ij;
    if (q1_v && q1_bj) bjl <= q1_ip;
    q2_v  <= q1_v && ((q1_bj && bjl == q1_ip) || q1_ij) && !fkn && !(fmq == {fage[25:22], q1_ip[31:8]}) && !flush && !rst;
    q2_ip <= q1_ip; q2_ij <= q1_ij;
    fnq   <= fno;
  end
  tetrium_bram #(.AW(8), .DW(28)) u_fm (.clk, .re(1'b1), .raddr(fh), .rdata(fmq), .we(fnq), .waddr(ft[7:0] ^ ft[15:8]), .wdata({fage[25:22], ft[31:8]}));
  wire         fgo = q2_v && fs == F_IDLE && !busy_i;
  logic        fw;                              // a read is under way

  // the walk through unrolled code: this copy's address, its store's offset, the next one's
  logic [31:0] fc;
  logic [15:0] fx, fo0;
  logic        fx_v;
  logic [8:0]  fpa;
  logic [31:0] fur;
  function automatic logic [31:0] uoff(input logic [31:0] m);   // {ModRM, offset}: the offset
    return (m[7:6] == 2'd2) ? {{8{m[31]}}, m[31:8]} : (m[7:6] == 2'd1) ? {{24{m[15]}}, m[15:8]} : 32'd0;
  endfunction
  logic [31:0] fuo, fcn;
  logic [15:0] fxn;
  logic [1:0]  fum;
  always_ff @(posedge clk) begin                // (F_UN: these, F_UX: what follows from them)
    fuo <= uoff(fur); fum <= fur[7:6];
    fcn <= fc + {27'd0, fdsc.tl} + ((fur[7:6] == 2'd2) ? 32'd4 : (fur[7:6] == 2'd1) ? 32'd1 : 32'd0);
  end
  assign fxn = (fuo[15:0] >= fdsc.us) ? fuo[15:0] - fdsc.us : fuo[15:0] + fdsc.ub[15:0];
  logic        fj;                              // the next copy starts unrolled code already known
  logic [1:0]  fjs;
  always_comb begin
    fj = 1'b0; fjs = '0;
    for (int i = 0; i < NS; i++) if (sv[i] && sun[i] && sp[i] == fprog && sf[i] == fcn && sd[i] == fxn) begin fj = 1'b1; fjs = 2'(i); end
  end
  logic        fuxq, fjq;                       // (registered: F_UY)
  logic [$bits(fjs)-1:0] fjsq;
  logic [15:0] fxnq;
  wire         fjv = fjq && sv[fjsq];           // (a store may just have forgotten it)
  always_ff @(posedge clk) begin fuxq <= fux; fjq <= fj; fjsq <= fjs; fxnq <= fxn; end
  assign f_req = (fs == F_HEAD || fs == F_RD || fs == F_UD || fs == F_JT) && !fw;
  wire   f_ak  = f_ack && fw;
  assign f_la  = fc + ((fs == F_UD) ? {27'd0, fdsc.tl} - 32'd1 : (fs == F_JT) ? {24'd0, fdsc.jo} : {23'd0, fn, 2'b00});
  wire fpd = ((fd ^ fv[31:0]) & fm[31:0]) == 32'd0, fpm = ((mdat ^ fv[31:0]) & fm[31:0]) == 32'd0;
  wire fux = fum == 2'd3 || fuo[31:16] != 16'd0 || (fx_v && fuo[15:0] != fx) || (fuo[15:0] != 16'd0 && fuo[15:0] < fdsc.us && fdsc.ub == 17'd0);
  always_comb begin
    fno = 1'b0;
    case (fs)
      F_CMP:   fno = !fpd && (fv[41] || fprog == 4'd15);
      F_RD:    fno = f_ak && (f_flt || ftj != fdsc.un || (!fpm && (fx_v || fprog == 4'd15)));
      F_JC:    fno = fd != ft + 32'd192;
      F_UY:    fno = fuxq;
      default: ;
    endcase
  end
                                    // the target of a computed jump
  always_ff @(posedge clk) begin
    fage <= fage + 26'd1;
    if (rst) begin fs <= F_IDLE; sv <= '0; fslot <= '0; fw <= 1'b0; fage <= '0; end
    else begin
      if (sw_bad) sv <= sv & ~c2_i;
      if (f_gnt) fw <= 1'b1; else if (f_ack) fw <= 1'b0;
      case (fs)
        F_IDLE: if (fgo) begin ft <= q2_ip; fc <= q2_ip; ftj <= q2_ij; fx_v <= 1'b0; fa <= 9'd0; fprog <= '0; fn <= '0; fs <= F_ARM; end
        F_ARM:  if (h_v && h_ok && !wt && !fw && !own) begin fs <= F_HEAD; fa <= 9'd0; end       // (from an instruction's start on A1 waits)
        F_HEAD: if (f_ak) begin fd <= mdat; fs <= f_flt ? F_IDLE : F_HW; end
        F_HW:   begin fa <= fa + 9'd1; fs <= F_CMP; end
        F_CMP: begin                            // heads of the programs, one a clock: entries 0 to 15 {first row of its pattern}
          fa <= fa + 9'd1; fprog <= fprog + 4'd1;
          if (fpd) begin fa <= fv[40:32]; fpa <= fv[40:32]; fprog <= fprog; fs <= F_RD; end
        end
        F_RD: if (f_ak) begin                   // one dword at a time (rare: once per loop and start of the game)
          fn <= fn + 7'd1; fa <= fa + 9'd1;
          if (!f_flt && !fpm) begin fprog <= fprog + 4'd1; fa <= {5'd0, fprog + 4'd1}; fn <= '0; fs <= F_HW; end   // (another program may begin the same way)
          else if (fm[32]) fs <= fdsc.un ? F_UD : (fdsc.jo != 8'd0) ? F_JT : F_END;
        end
        F_JT: if (f_ak) begin fd <= mdat; fs <= f_flt ? F_IDLE : F_JC; end
        F_JC: fs <= F_END;
        F_UD: if (f_ak) begin fur <= mdat; fs <= f_flt ? F_IDLE : F_UN; end
        F_UN: fs <= F_UX;
        F_UX: fs <= F_UY;
        F_UY: begin
          fn <= '0; fa <= fpa; fc <= fcn; fx <= fxnq; fx_v <= 1'b1; if (!fx_v) fo0 <= fuo[15:0];
          fs <= F_W0;
          if (!fuxq && (fuo[15:0] == 16'd0 || fjv)) begin
            fs <= F_IDLE; sf[(fjv) ? fjsq : fslot] <= ft; sd[fjv ? fjsq : fslot] <= fx_v ? fo0 : fuo[15:0]; sun[fjv ? fjsq : fslot] <= 1'b1; sp[fjv ? fjsq : fslot] <= fprog; sv[fjv ? fjsq : fslot] <= 1'b1; se_v[fjv ? fjsq : fslot] <= 1'b0;
            if (fjv) sl[fjsq] <= 16'(sx[fjsq] - ft);
            else begin sx[fslot] <= fcn; su[fslot] <= fcn - {23'd0, fdsc.mb}; sl[fslot] <= 16'(fcn - ft); fslot <= fslot + 2'd1; end
          end
        end
        F_W0: fs <= F_RD;                       // (the pattern memory's clock)
        default: begin
          fs <= F_IDLE;
          sf[fslot] <= ft; sh[fslot] <= ft + {28'd0, fdsc.eo}; se[fslot] <= ft + {28'd0, fdsc.e2}; se_v[fslot] <= fdsc.e2v; sun[fslot] <= 1'b0; sl[fslot] <= {7'd0, {fn, 2'b00} - {7'd0, fm_l}}; sp[fslot] <= fprog; sv[fslot] <= 1'b1; fslot <= fslot + 2'd1;
        end
      endcase
      if (fno) fs <= F_IDLE;
      if (take) fa <= {5'd0, sp[hs]};           // the head of the program that runs (bad_h)
      if (flush) begin fs <= F_IDLE; fw <= 1'b0; end
      if (inv) begin sv <= '0; if (fs != F_IDLE) fs <= F_IDLE; end
    end
  end

  always_ff @(posedge clk) fdsc <= dsc_t'(dm_q);    // (used from F_RD on, a clock or more after fprog has settled)
                             // bytes of the last dword behind the loop's end
  always_ff @(posedge clk) if (fs == F_RD && f_ak) fm_l <= fm[34:33];

  // ------------------------------------------------------------ sequencer
  qst_t        qs, qs1, qs2;
  dsc_t        dsc;
  logic [3:0]  it, it1, last;
  logic [5:0]  tv, tv1;                         // which stages hold a turn
  logic        stop, stop_i, nomore, hh;
  logic [31:0] hd;                              // the loop's head
  logic        past;                            // turn 0 can no longer be taken back
  logic [2:0]  hc;
  wire         hcd  = hc == 3'd5;
  wire         sure = past || last[3:1] != 3'd0 || hcd;
  logic [2:0]  ec;                              // clocks since the loop: no end before its last store is through
  logic        fin_i;
  logic [31:0] hx;                              // where the loop is left to
  logic [2:0]  uc;
  logic [31:0] hb, he;                          // the code's first byte, the address entered at
  logic        ns;                              // entered behind turn 0's store
  logic        ab;
  assign       hs   = hit[0] ? 2'd0 : hit[1] ? 2'd1 : hit[2] ? 2'd2 : 2'd3;
  assign       take = h_v && look && ckd && |hit && fs == F_IDLE && !own && !sn_wait && !act && !wt;
  assign       hold = own || (look && (!ckd || |hit)) || (fs == F_ARM ? h_ok && !wt && !fw : fs != F_IDLE);
  assign       fin_r = ns && !ab;
  assign       ip_hd = ab ? he : hd;
  assign       ip_end = hx;
  logic [31:0] hxb;                             // (the loop's first byte; unrolled: its end)
  always_ff @(posedge clk) hx <= hxb + (dsc.un ? 32'd0 : {23'd0, dsc.xo});
  dsc_t        tdsc;
  assign       tdsc = dsc_t'(dq_q);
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
      own <= 1'b1; qs <= Q_PRO; past <= 1'b0; hc <= '0; dsc <= tdsc; pc <= tdsc.st; hd <= sh[hs]; hb <= sun[hs] ? h_ip : sf[hs]; hxb <= sun[hs] ? sx[hs] : sf[hs]; uc <= '0; he <= h_ip; ns <= !sun[hs] && (h_ip != sh[hs]); ab <= 1'b0; it <= 4'd15; stop <= 1'b0; nomore <= 1'b0; hh <= 1'b0; tv <= '0;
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
            it <= it + 4'd1; tv <= {tv[4:0], !stop && !(irq_q && !dsc.un)} & tvm;
            if (irq_q && !stop && !dsc.un) begin stop <= 1'b1; last <= it; hh <= 1'b1; end
          end
          // the last turn's last row, and nobody behind it
          if (!dsc.un && stop && !ev_kill && sure && pc == dsc.dr && tv == 6'(6'd1 << dsc.nst)) begin qs <= Q_EPI; pc <= dsc.lpe + 9'd1; it <= last; tv <= '0; end
          if (stop && !ev_kill && tv == '0 && !hcd) hc <= hc + 3'd1;
          if (stop && tv == '0) uc <= uc + 3'd1;            // (unrolled code is never left half way: its last store comes first)
          if (stop && !ev_kill && sure && tv == '0 && (!dsc.un || uc == 3'd6)) begin qs <= Q_EPI; pc <= dsc.lpe + 9'd1; it <= last; end
        end
        default: begin
          if (pc != dsc.epe) pc <= pc + 9'd1;
          if (ec != 3'd5) ec <= ec + 3'd1;
          if (pc == dsc.epe && ec == 3'd5) begin qs <= Q_IDLE; fin_i <= 1'b1; fin_h <= hh; fin_f <= !dsc.un; skip <= hh; end
        end
      endcase
      // turns that should not have started
      if (ev_stop || ev_kill) begin
        if (qs == Q_LOOP && wrap) tv <= {tv[4:0], 1'b0} & ~(6'((7'd1 << 3'(it + 4'd1 - ev_l)) - 7'd1)) & tvm;
        else tv <= tv & ~(6'((7'd1 << 3'(it - ev_l)) - 7'd1));
      end
      if (ev_stop) begin stop <= 1'b1; last <= ev_t; hh <= 1'b0; rd_v <= 1'b1; end
      if (ev_abort) begin qs <= Q_IDLE; fin_i <= 1'b1; fin_h <= 1'b1; fin_f <= 1'b0; ab <= 1'b1; skip <= 1'b1; end
      if (qs != Q_EPI) ec <= '0;
      if (ev_kill && qs == Q_EPI) begin qs <= Q_EPI; pc <= dsc.lpe + 9'd1; it <= ev_t - 4'd1; fin_i <= 1'b0; ec <= '0; end
      if (ev_kill) begin stop <= 1'b1; last <= ev_t - 4'd1; hh <= 1'b1; skip <= 1'b1; rd_v <= 1'b0; end
    end
    else rd_v <= 1'b0;
    if (h_adv && !own) skip <= 1'b0;
    if (rst) skip <= 1'b0;
  end

  // ------------------------------------------------------------ register addresses (read step)
  function automatic logic [4:0] ra(input logic [3:0] t, input logic [2:0] n, input logic t8);
    return t8 ? {t[2:0], n[1:0]} : {t[1:0], n};
  endfunction
  uw_t         x;
  logic [4:0]  xa_r, xa_w, xa_b, xs_r, xs_w, xl_r, xl_w, xl_t, xw_r, xw_b;
  logic [3:0]  xa_t, xs_t, xl_tn, xw_tn;
  logic        xav, xsv, xlv, xwv;
  // a turn after the last one does nothing any more
  function automatic logic ok(input logic [3:0] t); logic [3:0] d; d = t - last; return !stop || d[3] || d == 4'd0; endfunction
  always_ff @(posedge clk) begin
    if (en) begin
      logic lp;
      it1 <= it; tv1 <= tv; x <= u;
      lp = (qs1 == Q_LOOP);
      xa_r <= ra(it1 - u.a_o, u.a_n, dsc.t8); xa_w <= ra(4'(it1 - 4'(u.a_s)), u.a_d, dsc.t8); xa_b <= ra(it1 - u.a_bo, u.a_bn, dsc.t8); xa_t <= 4'(it1 - 4'(u.a_s));
      xs_r <= ra(it1 - u.s_o, u.s_n, dsc.t8); xs_w <= ra(it1 - u.s_s, u.s_d, dsc.t8); xs_t <= it1 - u.s_s;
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
  // (small memories, one for each reader; what was written in the last clock isn't there yet: the programs never ask for it)
  logic [31:0] va_q, vs_q, vl_q, vw_q, ka_q, ks_q, kl_q, kw_q, xm_q;
  logic [8:0]  bt_rq;
  logic [7:0]  ba_q;
  logic [35:0] w_b;
  logic        v_we, x_we;
  logic [4:0]  rm [8];
  tetrium_pum #(.DW(32)) u_va (.clk, .we(v_we), .waddr(xa_w), .wdata(a_y), .raddr(xa_r), .rdata(va_q));
  tetrium_pum #(.DW(32)) u_vs (.clk, .we(v_we), .waddr(xa_w), .wdata(a_y), .raddr(xs_r), .rdata(vs_q));
  tetrium_pum #(.DW(32)) u_vl (.clk, .we(v_we), .waddr(xa_w), .wdata(a_y), .raddr(xl_r), .rdata(vl_q));
  tetrium_pum #(.DW(32)) u_vw (.clk, .we(v_we), .waddr(xa_w), .wdata(a_y), .raddr(xw_r), .rdata(vw_q));
  tetrium_pum #(.DW(32)) u_xm (.clk, .we(x_we), .waddr(xs_w), .wdata(s_y), .raddr(xl_r), .rdata(xm_q));
  wire  [4:0]  ka_a = x.a_sel ? {x.a_k[4:1], cy} : x.a_k;
  // (constants: a byte can go into the lowest two alone)
  tetrium_pum #(.DW(8))  u_ka0 (.clk, .we(k_we && kbe[0]), .waddr(kwa), .wdata(kwd[7:0]),   .raddr(ka_a),  .rdata(ka_q[7:0]));
  tetrium_pum #(.DW(8))  u_ka1 (.clk, .we(k_we && kbe[1]), .waddr(kwa), .wdata(kwd[15:8]),  .raddr(ka_a),  .rdata(ka_q[15:8]));
  tetrium_pum #(.DW(16)) u_ka2 (.clk, .we(k_we && kbe[2]), .waddr(kwa), .wdata(kwd[31:16]), .raddr(ka_a),  .rdata(ka_q[31:16]));
  tetrium_pum #(.DW(32)) u_ks  (.clk, .we(k_we), .waddr(kwa), .wdata(kwd), .raddr(x.s_k), .rdata(ks_q));      // (whole ones only)
  tetrium_pum #(.DW(32)) u_kl  (.clk, .we(k_we), .waddr(kwa), .wdata(kwd), .raddr(x.l_k), .rdata(kl_q));
  tetrium_pum #(.DW(32)) u_kw  (.clk, .we(k_we), .waddr(kwa), .wdata(kwd), .raddr(x.w_k), .rdata(kw_q));
  tetrium_pum #(.DW(9))  u_bt  (.clk, .we(b_we && bbe[0]), .waddr(bwa), .wdata({mdat[7:0] != 8'hFF, bwd[7:0]}), .raddr(xl_t), .rdata(bt_rq));
  tetrium_pum #(.DW(8))  u_ba  (.clk, .we(b_we && bbe[0]), .waddr(bwa), .wdata(bwd[7:0]), .raddr(xa_b), .rdata(ba_q));
  tetrium_pum #(.DW(9))  u_bw0 (.clk, .we(b_we && bbe[0]), .waddr(bwa), .wdata({bas || lq3.ne, bwd[7:0]}),   .raddr(xw_b), .rdata(w_b[8:0]));
  tetrium_pum #(.DW(9))  u_bw1 (.clk, .we(b_we && bbe[1]), .waddr(bwa), .wdata({bas || lq3.ne, bwd[15:8]}),  .raddr(xw_b), .rdata(w_b[17:9]));
  tetrium_pum #(.DW(9))  u_bw2 (.clk, .we(b_we && bbe[2]), .waddr(bwa), .wdata({bas || lq3.ne, bwd[23:16]}), .raddr(xw_b), .rdata(w_b[26:18]));
  tetrium_pum #(.DW(9))  u_bw3 (.clk, .we(b_we && bbe[3]), .waddr(bwa), .wdata({bas || lq3.ne, bwd[31:24]}), .raddr(xw_b), .rdata(w_b[35:27]));

  // ------------------------------------------------------------ add
  logic [31:0] gq;                            // the CPU's register
  logic [31:0] ar, a_a, a_b;
  logic        ar_v;                          // the add one clock ago was of a turn that exists
  logic        a_c, a_c0;
  logic [16:0] a_lo;
  logic [16:0] a_hi;
  always_comb begin
    a_a = (x.a_fw && ar_v) ? ar : va_q;
    if (x.a_z) a_a = '0;
    if (x.a_dk && x.a_bf) a_a[7:0] = 8'd0;
    a_b = ka_q;
    if (x.a_x)  a_b = {gq[31:8], gq[7:0] & {{2{!x.a_bf}}, {6{!x.a_bf && !x.a_sel}}}};
    if (x.a_t8) a_b[7:0] = (x.a_bf && lq3.v) ? mdat[7:0] : ba_q;
    a_b ^= {32{x.a_sub}};
    a_lo = {1'b0, a_a[15:0]} + {1'b0, a_b[15:0]} + 17'(x.a_ci ? cy ^ x.a_sub : x.a_sub);
    a_hi = {1'b0, a_a[31:16]} + {1'b0, a_b[31:16]} + 17'(a_lo[16]);
    a_y  = {x.a_h ? a_a[31:16] : a_hi[15:0], a_lo[15:0]};
    a_c  = (x.a_h ? a_lo[16] : a_hi[16]) ^ x.a_sub;
  end
  assign gr_n = u.a_k[2:0];
  assign need_g = qs1 == Q_PRO && u.a_v && u.a_x;
  always_ff @(posedge clk) if (en) gq <= gr_d;
  assign ev_t = (flt_k || alias_k) ? k_t : es_t;
  logic        es_v, es_c, es_nc, es_z, es_x;   // the add of the clock before could be the last turn's

  always_ff @(posedge clk) begin
    if (en) begin es_v <= xlp && xav && x.a_t != 2'd0; es_z <= x.a_t == 2'd2; es_c <= x.a_t == 2'd1; es_nc <= x.a_t == 2'd3; es_x <= a_c; es_t <= xa_t; end
    if (ev_rst || (en && ev_abort)) es_v <= 1'b0;
  end

  // (carry: stop on no more carry .. by the program: 1 carry, 2 zero, 3 no carry)
  assign ev_stop = es_v && ok(es_t) && ((es_c && es_x) || (es_z && (ar[7:0] == 8'd0) && (dsc.z8 || ar[31:8] == 24'd0)) || (es_nc && !es_x)) && !ev_kill;
  wire   awr = xav && en;
  assign v_we = awr && !x.a_dk && !(!xlp && x.a_t == 2'd1) && (!xlp || ok(xa_t));
  always_ff @(posedge clk) begin
    if (en) ar_v <= xav && (xlp || qs1 != Q_LOOP);
    if (awr) begin ar <= a_y; if (x.a_cw && (!xlp || ok(xa_t))) cy <= a_c; end
    if (awr && xlp && ok(xa_t) && x.a_t != 2'd0)
      fl <= {(a_a[31] ^ a_y[31]) & (a_b[31] ^ a_y[31]), a_y[31], a_y == 32'd0, a_a[4] ^ a_b[4] ^ a_y[4] ^ (x.a_sub || x.a_t == 2'd2), ~^a_y[7:0], a_c && x.a_t != 2'd2};   // (DEC: the addition before it does not carry)
  end

  // ------------------------------------------------------------ rotate, mask, add the piece before
  logic [31:0] sr, s_a, s_m;
  logic [4:0]  s_n;
  always_comb begin
    s_a = (x.s_fw && ar_v) ? ar : vs_q;
    s_n = rm[x.s_r];
    s_m = x.s_km ? ks_q : '1;
    if (x.s_shr) s_m &= 32'hFFFF_FFFF >> s_n;
    s_y = (32'({s_a, s_a} >> s_n) & s_m) + (x.s_acc ? sr : 32'd0);
  end
  always_ff @(posedge clk) if (xsv && en) sr <= s_y;
  assign x_we = xsv && en && (!xlp || ok(xs_t));

  // ------------------------------------------------------------ load address
  logic [31:0] l_x, l_y;
  logic [8:0]  l_t, mdq;
  always_ff @(posedge clk) if (en) mdq <= {mdat[7:0] != 8'hFF, mdat[7:0]};
  always_comb begin
    case (x.l_b)
      2'd0:    l_x = '0;
      2'd1:    l_x = x.l_fw ? sr : xm_q;
      2'd2:    l_x = (x.l_fw && ar_v) ? ar : vl_q;
      default: l_x = hb;
    endcase
    l_t = (x.l_tf && !xlp) ? {1'b1, w_b[35], w_b[26], w_b[17], w_b[8], 4'd0} :   // (behind the loop: which pixels were drawn)
          (x.l_tf && x.l_te) ? {mdat[7:0] != 8'hFF, mdat[7:0]} : x.l_tf ? mdq : bt_rq;      // (a byte just loaded, one a clock old)
    if ((x.l_te || (x.l_tf && xlp)) && x.l_b != 2'd3) l_x[7:0] = l_t[7:0];
    l_y = l_x + ((x.l_b == 2'd3) ? {24'd0, x.l_tn, x.l_k} : kl_q);
  end
  // the load's way to its data
  lq_t lq0, lq1, lq2;
  logic       wq0, wq1, wq2, wq3;
  logic [3:0] wt0, wt1, wt2, wt3;
  always_ff @(posedge clk) begin
    if (en) begin
      l_aq <= l_y;
      lq0 <= '{v: xlv && !(x.l_gw && !x.l_dk) && (!xlp || ok(xl_tn)), lp: xlp, t: xl_tn, d: x.l_dk ? (x.l_dk && x.l_gw) ? {2'd0, x.l_d} : {x.l_ln[1] & x.l_sz, x.l_ln[0] & x.l_sz, x.l_d} : xl_w, ln: x.l_ln, sz: x.l_sz, dk: x.l_dk, dr: (x.l_dk && x.l_gw), ne: l_t[8], ck: x.l_b == 2'd3 && x.l_tf && !x.l_te && x.l_dk, dd: x.l_b == 2'd3 && x.l_te && !x.l_tf, cz: x.l_b == 2'd3 && x.l_te && x.l_tf && x.l_dk};
      lq1 <= lq0; lq2 <= lq1; lq3 <= lq2;
    end
    if (ev_rst || (en && ev_abort)) begin lq0.v <= 1'b0; lq1.v <= 1'b0; lq2.v <= 1'b0; lq3.v <= 1'b0; end
  end

  assign l_v  = xlv && !(x.l_gw && !x.l_dk) && (!xlp || ok(xl_tn)) && !ev_abort;
  assign l_a  = l_y;
  assign l_sz = x.l_sz;
  assign l_wr = !xlp && x.l_b == 2'd0;
  assign gw_v = xlv && x.l_gw && !x.l_dk && !ev_abort;
  assign gw_n = x.l_d;
  assign gw_d = (x.l_b == 2'd3) ? {w_b[34:27], w_b[25:18], w_b[16:9], w_b[7:0]} : l_y;
  // constants: a dword, or a byte into one of four lanes; from a register (a_dk)
  wire        kmw = (en && lq3.v && lq3.dk && !lq3.dr && !lq3.ck) || bt_k;
  wire        kas = xav && x.a_dk;          // (address and data don't wait for EN, which is late: only the write does)
  wire        kaw = kas && en;
  assign k_we = kmw || kaw;
  assign kbe = (kas || bt_k || lq3.sz || lq3.ln == 2'd3) ? 4'hF : 4'(4'd1 << lq3.ln);
  assign kwa = kas ? {x.a_k[4:3], x.a_d} : bt_k ? bt_a[4:0] : lq3.d;
  assign kwd = kas ? a_y : bt_k ? fv[31:0] : lq3.dd ? uoff(mdat) : lq3.sz ? mdat : (lq3.ln == 2'd3) ? {{24{mdat[7]}}, mdat[7:0]} : {4{mdat[7:0]}};
  always_ff @(posedge clk) begin
    if ((bt_k && bt_a[4:3] == 2'd0) || (en && lq3.v && lq3.dk && lq3.dr)) rm[bt_k ? bt_a[2:0] : lq3.d[2:0]] <= bt_k ? fm[4:0] : lq3.ln[0] ? -mdat[4:0] : mdat[4:0];
  end
  // bytes: of a load, or of a register before the loop (a_x with a_dk = 0 and a_t = 1: B too)
  wire        bmw = en && lq3.v && !lq3.dk;
  assign bas = xav && !xlp && x.a_t == 2'd1, baw = bas && en;
  assign bwa = bas ? xa_w : lq3.d;
  assign bbe = bas ? 4'hF : 4'(4'd1 << lq3.ln);
  assign bwd = bas ? a_y : {4{mdat[7:0]}};
  assign b_we = bmw || baw;

  // ------------------------------------------------------------ store; the pages of the stores still to come
  logic [31:0] w_x, w_y;
  logic [19:0] pg [4];
  logic [3:0]  pgv;
  always_comb begin
    w_x = (x.w_fw && ar_v) ? ar : vw_q;
    if (x.w_o == 3'd7) w_x = '0;
    w_y = w_x + kw_q;
  end
  wire wok = xwv && (!xlp || ok(xw_tn)) && !(ns && xlp && !past && xw_tn == 4'd0);
  always_ff @(posedge clk) begin
    if (en) begin
      if (wok && (x.w_sz == 2'd3)) begin pg[xw_tn[1:0]] <= w_y[31:12]; pgv[xw_tn[1:0]] <= 1'b1; end
      if (!xlp) pgv <= '0;
      wq0 <= w_v && xlp; wq1 <= wq0; wq2 <= wq1; wq3 <= wq2; wt0 <= xw_tn; wt1 <= wt0; wt2 <= wt1; wt3 <= wt2;
    end
    if (ev_rst || (en && ev_abort)) begin wq0 <= 1'b0; wq1 <= 1'b0; wq2 <= 1'b0; wq3 <= 1'b0; end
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
  wire   flt_w   = fltw && wq3 && ok(wt3);
  assign flt_k   = flt_w || (flt && lq3.v && lq3.lp && ok(lq3.t));
  assign alias_k = al_q && ok(al_t);
  assign k_t     = flt_w ? wt3 : flt_k ? lq3.t : al_t;
  // What the program takes for granted, checked before its first store: the code's first bytes are still those, a constant's low byte
  // is zero, a register has the value the turn before would have left (the add's result against the rotated one)
  logic  gd_v, bad_h;
  always_ff @(posedge clk) begin
    if (en) begin
      gd_v  <= xav && !xlp && qs2 == Q_PRO && x.a_t == 2'd2;
      bad_h <= (lq3.v && lq3.ck && (((mdat ^ fv[31:0]) & fm[31:0]) != 32'd0)) || (lq3.v && lq3.cz && mdat[7:0] != 8'd0) || (gd_v && ar != sr);
    end
    if (ev_rst || (en && ev_abort)) begin gd_v <= 1'b0; bad_h <= 1'b0; end
  end
  assign ev_abort = (bad_h || (ev_kill && dsc.un) || (flt && lq3.v && !lq3.lp && (qs == Q_PRO || qs == Q_LOOP)) || (ev_kill && !past && ev_t == 4'd0));
  assign ev_kill = (qs == Q_LOOP || qs == Q_EPI) && (flt_k || alias_k);   // also just behind the loop: the last turn's store may still fault
`ifdef PUDBG
  // what happened, counted per program: starts, ends, back to the head, aborts (head, fault, alias), loops forgotten, found, misses
  int dc [16][8]; int dn_ = 0, fl_ = 0, fc_ = 0;
  always_ff @(posedge clk) begin
    if (take) dc[sp[hs]][0] <= dc[sp[hs]][0] + 1;
    if (en && fin) dc[sp_r][fin_h ? 2 : 1] <= dc[sp_r][fin_h ? 2 : 1] + 1;
    if (en && ev_abort) dc[sp_r][bad_h ? 3 : alias_k ? 5 : 4] <= dc[sp_r][bad_h ? 3 : alias_k ? 5 : 4] + 1;
    for (int i = 0; i < NS; i++) if (sw_bad && c2_i[i]) begin dc[sp[i]][6] <= dc[sp[i]][6] + 1; if (dc[sp[i]][6] < 5) $display("PU forget %0d off %h sz %0d", sp[i], cmq, c2_z); end
    if (fs == F_END || (fs == F_UY && !fuxq && (fuo[15:0] == 0 || fjv))) begin dc[fprog][7] <= dc[fprog][7] + 1; if (dc[fprog][7] < 5) $display("PU found %0d at %h end %h", fprog, ft, fcn); end
    if (take) sp_r <= sp[hs];
    dn_ <= dn_ + 1; if (fgo) begin fl_ <= fl_ + 1; if (dn_ > 700000) $display("PU look %h %0d", q2_ip, q2_ij); end if (fs != F_IDLE) fc_ <= fc_ + 1;
    if (dn_ == 1500000) $display("PU looked %0d times, %0d clocks", fl_, fc_);
    if (fin && en && ab) $display("PU abort %0d bad %b at %h", sp_r, bad_h, he);
    if (dn_ == 1500000) for (int i = 0; i < 12; i++) $display("PU prog %0d takes %0d ends %0d heads %0d | abort code %0d fault %0d alias %0d | forgotten %0d found %0d", i, dc[i][0], dc[i][1], dc[i][2], dc[i][3], dc[i][4], dc[i][5], dc[i][6], dc[i][7]);
  end
  logic [3:0] sp_r;
`endif
endmodule

// A 32-word memory of the unit. In simulation, a word written in the last clock reads as garbage (as the chip doesn't promise it).
module tetrium_pum #(parameter int DW = 32) (
    input  logic          clk, we,
    input  logic [4:0]    waddr, raddr,
    input  logic [DW-1:0] wdata,
    output logic [DW-1:0] rdata
);
  logic [DW-1:0] q;
  tetrium_mlab #(.AW(5), .DW(DW)) u_m (.clk, .we, .waddr, .wdata, .raddr, .rdata(q));
`ifdef SIM
  logic       wq;
  logic [4:0] aq;
  always_ff @(posedge clk) begin wq <= we; aq <= waddr; end
  assign rdata = (wq && aq == raddr) ? ~q : q;
`else
  assign rdata = q;
`endif
endmodule
