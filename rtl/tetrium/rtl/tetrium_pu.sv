// SPDX-License-Identifier: GPL-3.0-or-later
`include "tetrium_cfg.svh"
// A small programmable drawing unit in the address stage: it runs a game's known drawing loops from a
// program of its own.  One row of the program = one clock: an add, a rotate + mask, a load and a store side
// by side, from different turns of the loop (modulo schedule).  Loop variables live in a rotating file, so
// the state at the start of the last turns is always there: interrupt, fault and overlap of source and
// destination all go back to a turn's start.  Loads and stores go down the CPU's own pipeline as uops
// (tetrium_agu), one a clock, and come back in order.
// PU_BIG: 32 programs, 1024 rows, 8 loops known at a time (else 16, 512, 4).
// PU_LOAD: the programs' memories can be written from outside (two I/O ports, tetrium_core): a control word {stop, go, memory (0 programs,
// 1 patterns, 2 stores), address}, then dwords, lowest first: 5 a program row, 3 a pattern row, 1 for eight entries of the store table.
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
    output logic [`PU_NH-1:0][11:0] hl,         // the ways in, for decode's hint
    output logic [`PU_NH-1:0] hlv,
    input  logic        ld_c, ld_w,            // a control word, a data word from outside
    input  logic [31:0] ld_d,
    input  logic        wt,                    // its last run's uops are still in the pipeline
    output logic        hold,                  // A1 waits
    output logic        act,                   // the unit has uops to issue or data to take
    output logic        need_g,                // it reads register gr_n in this step (and uses it in the next)
    output logic [2:0]  gr_n,
    input  logic [31:0] gr_d,
    output logic        gr_es,                 // ... or the base of ES less that of DS
    input  logic        gr_eok,                // (ES: 4096 readable bytes)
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
  localparam int UWR = (UWW + 3) / 4 * 4;      // the program memory's width
`ifdef PU_BIG
  localparam int PW = 5, RW = 10, NS = 8;      // bits of a program's number, of a row's; loops known at a time
`else
  localparam int PW = 4, RW = 9, NS = 4;
`endif
  localparam int SW = $clog2(NS);
  localparam int NP32 = (2 << PW) >> 5;        // (the constants' 32 rows come after the descriptors' two each)
  typedef struct packed { logic [7:0] jb, jo; logic un; logic [4:0] tl; logic [15:0] us; logic [16:0] ub; logic [8:0] mb; logic [8:0] xo; logic z8, e2v; logic [3:0] e2, eo; logic [RW-1:0] st; logic [2:0] nst; logic [RW-1:0] dr, lp, lpe, epe; logic t8; } dsc_t;   // (stages - 1, the last one's last row)
  typedef enum logic [3:0] { F_IDLE, F_ARM, F_HEAD, F_HW, F_CMP, F_RD, F_JT, F_JC, F_END, F_UD, F_UN, F_UX, F_UY, F_W0 } fst_t;
  typedef enum logic [1:0] { Q_IDLE, Q_PRO, Q_LOOP, Q_EPI } qst_t;
  typedef struct packed { logic v, lp; logic [3:0] t; logic [4:0] d; logic [1:0] ln; logic sz, dk, dr, ne, ck, dd, cz, zz; logic [1:0] q; } lq_t;
  // (names used before the place they belong to)
  logic [PW-1:0] fprog;
  logic [PW-1:0] sp [NS];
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
  logic alias_k, dv_k;
  logic dv_mul;                                // (Descent 2: a factor from a table instead of the divisor)
  logic [3:0] dv_t;
  logic [31:0] d_st, d_sp, d_qo;
  logic [3:0] k_t;
  logic [3:0] es_t;
  logic [31:0] l_aq;
  logic [SW-1:0] hs;
  wire fltw = flt;
  wire ev_rst = rst || flush;
  logic irq_q;
  always_ff @(posedge clk) irq_q <= irq;

  // ------------------------------------------------------------ program memory (3 blocks) and descriptors
  logic [RW-1:0] pc;
  logic [UWR-1:0] ur;
  logic        ldo, um_we, pm_we, cm_we, ldc;  // (from outside: open, writes; the small memories are to be filled again)
  logic [PW+7:0] lda;
  logic [159:0] ldw;
`ifdef PU_LOAD
  logic [1:0]  ldm;
  logic [2:0]  ldn;                            // dwords of this row so far
  logic [3:0]  lds;                            // entries of the store table still to write
  assign um_we = ldn == 3'd5 && ldm == 2'd0, pm_we = ldn == 3'd3 && ldm == 2'd1, cm_we = lds != 4'd0;
  always_ff @(posedge clk) begin
    ldc <= ld_c && ld_d[30];
    if (ld_c) begin ldo <= (ldo || ld_d[31]) && !ld_d[30]; ldm <= ld_d[29:28]; lda <= ld_d[PW+7:0]; ldn <= '0; lds <= '0; end
    else begin
      if (um_we || pm_we || cm_we) lda <= lda + 1'b1;
      if (um_we || pm_we) ldn <= '0;
      if (cm_we) begin lds <= lds - 4'd1; ldw <= ldw >> 2; end
      if (ld_w && ldo) begin
        if (ldm == 2'd2) begin ldw[15:0] <= ld_d[15:0]; lds <= 4'd8; end
        else begin ldw[32*ldn +: 32] <= ld_d; ldn <= ldn + 3'd1; end
      end
    end
    if (rst) begin ldo <= 1'b0; ldc <= 1'b0; ldn <= '0; lds <= '0; end
  end
`ifdef SIM
  always_ff @(posedge clk) if (!rst && ldc && $test$plusargs("pudump")) begin        // what arrived
    $writememh("pu_um.out", u_um.mem); $writememh("pu_pm.out", u_pm.mem); $writememh("pu_cm.out", u_cm.mem); $display("PU programs loaded");
  end
  always_ff @(posedge clk) if (!rst && ld_w && ldo && (um_we || pm_we || cm_we)) $fatal(1, "pu: a dword too early");
`endif
  tetrium_pram #(.AW(RW), .DW(UWR), .FILE(`PU_UM_FILE)) u_um (.clk, .re(en), .raddr(pc), .rdata(ur), .we(um_we), .waddr(lda[RW-1:0]), .wdata(ldw[UWR-1:0]));
`else
  assign ldo = 1'b0, um_we = 1'b0, pm_we = 1'b0, cm_we = 1'b0, ldc = 1'b0, lda = '0, ldw = '0;
  tetrium_rom #(.AW(RW), .DW(UWR), .FILE(`PU_UM_FILE)) u_um (.clk, .re(en), .addr(pc), .q(ur));
`endif
  uw_t u;
  assign u = uw_t'(ur[UWW-1:0]);
  // patterns: 32 bits of code, 32 bits which count ... ; descriptor of a program: rows, turns held
  // Its last rows: descriptors and fixed constants, copied to the small memories after a reset
  logic [RW-1:0] fa;
  logic [41:0] fv, fm;
  logic        bt_r, bt_q;                     // after a reset: copying
  logic [PW+2:0] bt_n, bt_a;
  wire  [RW-1:0] pma = bt_r ? {{(RW-PW-2){1'b1}}, bt_n[PW+1:0]} : fa;
`ifdef PU_LOAD
  tetrium_pram #(.AW(RW), .DW(84), .FILE(`PU_PM_FILE)) u_pm (.clk, .re(1'b1), .raddr(pma), .rdata({fm, fv}), .we(pm_we), .waddr(lda[RW-1:0]), .wdata(ldw[83:0]));
`else
  tetrium_rom #(.AW(RW), .DW(84), .FILE(`PU_PM_FILE)) u_pm (.clk, .re(1'b1), .addr(pma), .q({fm, fv}));
`endif
  always_ff @(posedge clk) begin
    if (rst || ldc) begin bt_r <= 1'b1; bt_n <= '0; end
    else if (bt_r) begin bt_n <= bt_n + 1'b1; if (&bt_n[PW+1:0]) bt_r <= 1'b0; end
    bt_q <= bt_r && !rst; bt_a <= bt_n;
  end
  // (eo: the turns' boundary, where the unit takes over, behind the code's first byte; e2: a second way in, in front of which
  //  only the first turn's store lies, ns; xo: where the loop is left to; z8: the count is a byte)
  // (jo: where the code holds the address of its table of endings, which lies 192 (^ jb) bytes behind its start; 0: no such table)
  // (tl, rolled loops: 0, 1 how a clear pixel is told, 2 entered by a computed jump at any address up to 4 * (mb / 2), not at its head, and no
  //  registers to write behind it: needn't wait for the last store's fault first)
  // (un: unrolled code, entered by a computed jump at the copy which draws the first pixel, and left behind the last one.  tl: a
  //  copy's length up to its store's ModRM byte; the stores' offsets go down by us, or up by ub where that would be below zero, the
  //  last copy's is zero; mb: bytes in front of the end from which on the unit isn't worth it)
  logic [83:0] bt_d;
  always_ff @(posedge clk) begin
    if (bt_q && !bt_a[0]) bt_d <= {fm, fv};
  end
  wire         bt_w = bt_q && !bt_a[PW+1] && bt_a[0];
  localparam int DSW = $bits(dsc_t);
  wire  [167:0] bt_2 = {fm, fv, bt_d};
  logic [DSW-1:0] dm_q, dq_q;                    // (the finder's copy, the sequencer's)
  tetrium_mlab #(.AW(PW), .DW(DSW)) u_dm (.clk, .we(bt_w), .waddr(bt_a[PW:1]), .wdata(bt_2[DSW-1:0]), .raddr(fprog), .rdata(dm_q));
  tetrium_mlab #(.AW(PW), .DW(DSW)) u_dq (.clk, .we(bt_w), .waddr(bt_a[PW:1]), .wdata(bt_2[DSW-1:0]), .raddr(sp[hs]), .rdata(dq_q));
  wire bt_k = bt_q && (bt_a >> 5) == (PW+3)'(NP32);                 // a constant: its number, value; a rotate count

  // ------------------------------------------------------------ loops known: address, length, program
  logic [31:0] sf [NS];                       // first byte,
  logic [31:0] sh [NS], se [NS];             // ways in
  logic [NS-1:0] se_v;
  logic [15:0] sl [NS];
  logic [31:0] su [NS], sx [NS];             // unrolled code: entries in front of su only; its end
  logic [15:0] sd [NS];                       // ... its first copy's offset
  logic [NS-1:0] sun;
  logic [NS-1:0] sci;                         // a loop entered by a computed jump only, at any of its copies (up to su; sx the same)

  logic [NS-1:0] sv, shit, swr, hit_q, hit;
  logic [PW+7:0] co [NS];
  logic [1:0]  sn_zq, sq_z;
  logic        sq_v;
  logic [31:0] sq_a;

  // a store into a loop: into a constant that the program reads again at every start, or the loop is forgotten
  always_comb
    for (int i = 0; i < NS; i++) shit[i] = sv[i] && (((sun[i] || sci[i]) && h_ij && (h_ip >= sf[i]) && (h_ip < su[i])) || (!sun[i] && !sci[i] && (h_ip == sh[i] || (se_v[i] && h_ip == se[i]))));
  always_ff @(posedge clk) begin
    for (int i = 0; i < NS; i++) begin
      logic [31:0] d;
      d = sq_a - sf[i];
      swr[i] <= !rst && sq_v && ((d < {16'd0, sl[i]}) || (d >= 32'hFFFF_FFFD));
      co[i]  <= (d[31] || sun[i] || d[30:8] != '0) ? '1 : {sp[i], d[7:0]};
    end
    sn_zq <= sq_z;
    sq_v <= sn_v && !rst; sq_a <= sn_a - base; sq_z <= sn_sz;
  end
  // ... its offset looked up: how long a store may be there
  logic        c2_v, c2_x;
  logic [NS-1:0] c2_i, swh;
  logic [1:0]  c2_z, cmq;
  logic [PW+7:0] cma;
  assign swh = swr & sv;
  always_comb begin
    cma = '0;
    for (int i = 0; i < NS; i++) if (swh[i]) cma |= co[i];
  end
`ifdef PU_LOAD
  tetrium_pram #(.AW(PW+8), .DW(2), .FILE(`PU_CM_FILE)) u_cm (.clk, .re(1'b1), .raddr(cma), .rdata(cmq), .we(cm_we), .waddr(lda), .wdata(ldw[1:0]));   // {program, offset}: 0 none, 1, 2, 4 bytes
`else
  tetrium_rom #(.AW(PW+8), .DW(2), .FILE(`PU_CM_FILE)) u_cm (.clk, .re(1'b1), .addr(cma), .q(cmq));   // {program, offset}: 0 none, 1, 2, 4 bytes
`endif
  always_ff @(posedge clk) begin
    c2_v <= !rst && |swh; c2_i <= swh; c2_z <= sn_zq;
    c2_x <= (&cma) || (swh & (swh - NS'(1))) != '0;
  end
  wire sw_bad  = c2_v && (c2_x || cmq <= c2_z);
  wire sn_wait = sn_b || sn_v || sq_v || |swh || c2_v;
  // A1's instruction: with the hint it waits for a clock, in which its whole address is compared
  logic        ckd, anyu;
  wire         h_okl = h_ok && !ldo && !bt_r;     // (not while the programs are being changed)
  wire         look = h_okl && (h_hint || (h_ij && anyu)) && !skip && !irq_q;
  assign       hit = hit_q & sv;
  always_ff @(posedge clk) begin
    anyu <= |(sv & (sun | sci));
    if (rst || flush || !h_v || h_adv || fs != F_IDLE) ckd <= 1'b0;
    else if (look && !ckd) begin ckd <= 1'b1; hit_q <= shit; end
  end
  always_comb
    for (int i = 0; i < NS; i++) begin
      hl[2*i]  = sh[i][11:0]; hlv[2*i]  = sv[i] && !sun[i] && !sci[i];
      hl[2*i+1] = se[i][11:0]; hlv[2*i+1] = sv[i] && !sun[i] && se_v[i];
    end

  // ------------------------------------------------------------ finder: reads the code at a jump's target (once)

  logic [31:0] ft, fd;
  logic [9:0]  fn;

  logic [SW-1:0] fslot;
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
    for (int i = 0; i < NS; i++) if (sv[i] && (q1_ip == sf[i] || ((sun[i] || sci[i]) && q1_ip >= sf[i] && q1_ip < sx[i]))) fkn = 1'b1;
  end
  always_ff @(posedge clk) begin
    q1_v  <= h_v && h_okl && h_adv && !rst; q1_ip <= h_ip; q1_ij <= h_ij;
    q1_bj <= (back[31:11] == '0) && (back[10:0] != '0) && !h_ij;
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
  logic [RW-1:0] fpa;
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
  logic [SW-1:0] fjs;
  always_comb begin
    fj = 1'b0; fjs = '0;
    for (int i = 0; i < NS; i++) if (sv[i] && sun[i] && sp[i] == fprog && sf[i] == fcn && sd[i] == fxn) begin fj = 1'b1; fjs = SW'(i); end
  end
  logic        fuxq, fjq;                       // (registered: F_UY)
  logic [$bits(fjs)-1:0] fjsq;
  logic [15:0] fxnq;
  wire         fjv = fjq && sv[fjsq];           // (a store may just have forgotten it)
  always_ff @(posedge clk) begin fuxq <= fux; fjq <= fj; fjsq <= fjs; fxnq <= fxn; end
  assign f_req = (fs == F_HEAD || fs == F_RD || fs == F_UD || fs == F_JT) && !fw;
  wire   f_ak  = f_ack && fw;
  assign f_la  = fc + ((fs == F_UD) ? {27'd0, fdsc.tl} - 32'd1 : (fs == F_JT) ? {24'd0, fdsc.jo} : {20'd0, fn, 2'b00});
`ifdef PU_BIG
  wire [RW-1:0] fpn = {fv[40:32], 1'b0};       // a program's pattern starts at an even row
`else
  wire [RW-1:0] fpn = fv[40:32];
`endif
  wire fpd = ((fd ^ fv[31:0]) & fm[31:0]) == 32'd0, fpm = ((mdat ^ fv[31:0]) & fm[31:0]) == 32'd0;
  wire fux = fum == 2'd3 || fuo[31:16] != 16'd0 || (fx_v && fuo[15:0] != fx) || (fuo[15:0] != 16'd0 && fuo[15:0] < fdsc.us && fdsc.ub == 17'd0);
  always_comb begin
    fno = 1'b0;
    case (fs)
      F_CMP:   fno = !fpd && (fv[41] || (&fprog));
      F_RD:    fno = f_ak && (f_flt || (ftj ? !fdsc.un && !fdsc.tl[2] : fdsc.un) || (!fpm && (fx_v || (&fprog))));
      F_JC:    fno = fd != ft + {24'd0, fdsc.jb ^ 8'd192};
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
        F_IDLE: if (fgo) begin ft <= q2_ip; fc <= q2_ip; ftj <= q2_ij; fx_v <= 1'b0; fa <= '0; fprog <= '0; fn <= '0; fs <= F_ARM; end
        F_ARM:  if (h_v && h_okl && !wt && !fw && !own) begin fs <= F_HEAD; fa <= '0; end       // (from an instruction's start on A1 waits)
        F_HEAD: if (f_ak) begin fd <= mdat; fs <= f_flt ? F_IDLE : F_HW; end
        F_HW:   begin fa <= fa + 1'b1; fs <= F_CMP; end
        F_CMP: begin                            // heads of the programs, one a clock: entries 0 to 15 {first row of its pattern}
          fa <= fa + 1'b1; fprog <= fprog + 1'b1;
          if (fpd) begin fa <= fpn; fpa <= fpn; fprog <= fprog; fs <= F_RD; end
        end
        F_RD: if (f_ak) begin                   // one dword at a time (rare: once per loop and start of the game)
          fn <= fn + 10'd1 + {1'b0, fv[40:32]}; fa <= fa + 1'b1;   // (the pattern may leave out a piece)
          if (!f_flt && !fpm) begin fprog <= fprog + 1'b1; fa <= RW'(fprog) + 1'b1; fn <= '0; fs <= F_HW; end   // (another program may begin the same way)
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
            fs <= F_IDLE; sf[(fjv) ? fjsq : fslot] <= ft; sd[fjv ? fjsq : fslot] <= fx_v ? fo0 : fuo[15:0]; sun[fjv ? fjsq : fslot] <= 1'b1; sci[fjv ? fjsq : fslot] <= 1'b0; sp[fjv ? fjsq : fslot] <= fprog; sv[fjv ? fjsq : fslot] <= 1'b1; se_v[fjv ? fjsq : fslot] <= 1'b0;
            if (fjv) sl[fjsq] <= 16'(sx[fjsq] - ft);
            else begin sx[fslot] <= fcn; su[fslot] <= fcn - {23'd0, fdsc.mb}; sl[fslot] <= 16'(fcn - ft); fslot <= fslot + 1'b1; end
          end
        end
        F_W0: fs <= F_RD;                       // (the pattern memory's clock)
        default: begin
          fs <= F_IDLE;
          sf[fslot] <= ft; sh[fslot] <= ft + {28'd0, fdsc.eo} + {16'd0, fdsc.us}; se[fslot] <= ft + {28'd0, fdsc.e2}; se_v[fslot] <= fdsc.e2v; sun[fslot] <= 1'b0; sci[fslot] <= fdsc.tl[2];
          if (fdsc.tl[2]) begin su[fslot] <= ft + {22'd0, fdsc.mb[8:1], 2'd0}; sx[fslot] <= ft + {22'd0, fdsc.mb[8:1], 2'd0}; end
          sl[fslot] <= {4'd0, {fn, 2'b00} - {10'd0, fm_l}}; sp[fslot] <= fprog; sv[fslot] <= 1'b1; fslot <= fslot + 1'b1;
        end
      endcase
      if (fno) fs <= F_IDLE;
      if (take) fa <= RW'(sp[hs]);           // the head of the program that runs (bad_h)
      if (flush) begin fs <= F_IDLE; fw <= 1'b0; end
      if (inv || ldo) begin sv <= '0; if (fs != F_IDLE) fs <= F_IDLE; end
    end
  end

  always_ff @(posedge clk) fdsc <= dsc_t'(dm_q);    // (used from F_RD on, a clock or more after fprog has settled)
                             // bytes of the last dword behind the loop's end
  always_ff @(posedge clk) if (fs == F_RD && f_ak) fm_l <= fm[34:33];

  // ------------------------------------------------------------ sequencer
  qst_t        qs, qs1, qs2;
  dsc_t        dsc;
  wire         nh = dsc.un || dsc.mb[0];        // (the turn's number is in the address alone: no way back to its head)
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
  always_comb begin hs = '0; for (int i = NS-1; i > 0; i--) if (hit[i]) hs = SW'(i); if (hit[0]) hs = '0; end
  assign       take = h_v && look && ckd && |hit && fs == F_IDLE && !own && !sn_wait && !act && !wt;
  assign       hold = own || (look && (!ckd || |hit)) || (fs == F_ARM ? h_okl && !wt && !fw : fs != F_IDLE);
  assign       fin_r = ns && !ab;
  assign       ip_hd = ab ? he : hd;
  assign       ip_end = hx;
  logic [31:0] hxb;                             // (the loop's first byte; unrolled: its end)
  always_ff @(posedge clk) hx <= hxb + (dsc.un ? 32'd0 : {23'd0, dsc.xo} + {15'd0, dsc.ub});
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
      own <= 1'b1; qs <= Q_PRO; past <= 1'b0; hc <= '0; dsc <= tdsc; pc <= tdsc.st; hd <= sh[hs]; hb <= sun[hs] ? h_ip : sf[hs]; hxb <= sun[hs] ? sx[hs] : sf[hs]; uc <= '0; he <= h_ip; ns <= !sun[hs] && !sci[hs] && (h_ip != sh[hs]); ab <= 1'b0; it <= 4'd15; stop <= 1'b0; nomore <= 1'b0; hh <= 1'b0; tv <= '0;
    end
    else if (en && busy_i) begin
      qs1 <= ev_abort ? Q_IDLE : qs; qs2 <= ev_abort ? Q_IDLE : qs1; fin_i <= 1'b0; fin <= fin_i; if (fin) own <= 1'b0; rd_v <= 1'b0;
      case (qs)
        Q_IDLE: ;
        Q_PRO: begin
          pc <= pc + 1'b1;
          if (pc + 1'b1 == dsc.lp) begin qs <= Q_LOOP; it <= 4'd0; tv <= 6'd1; end
        end
        Q_LOOP: begin
          pc <= wrap ? dsc.lp : pc + 1'b1; if (it[3]) past <= 1'b1;
          if (wrap) begin
            it <= it + 4'd1; tv <= {tv[4:0], !stop && !(irq_q && !nh)} & tvm;
            if (irq_q && !stop && !nh) begin stop <= 1'b1; last <= it; hh <= 1'b1; end
          end
          // the last turn's last row, and nobody behind it
          if (!nh && stop && !ev_kill && sure && pc == dsc.dr && tv == 6'(6'd1 << dsc.nst)) begin qs <= Q_EPI; pc <= dsc.lpe + 1'b1; it <= last; tv <= '0; end
          if (stop && !ev_kill && tv == '0 && !hcd) hc <= hc + 3'd1;
          if (stop && tv == '0) uc <= uc + 3'd1;            // (unrolled code is never left half way: its last store comes first)
          if (stop && !ev_kill && sure && tv == '0 && (!nh || uc == 3'd6 || (dsc.tl[2] && !dsc.un))) begin qs <= Q_EPI; pc <= dsc.lpe + 1'b1; it <= last; end
        end
        default: begin
          if (pc != dsc.epe) pc <= pc + 1'b1;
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
      if (ev_kill && qs == Q_EPI && !ev_abort) begin qs <= Q_EPI; pc <= dsc.lpe + 1'b1; it <= ev_t - 4'd1; fin_i <= 1'b0; ec <= '0; end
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
  logic [7:0]  tc;                             // the clear pixel's value: FF, or 0 (Dark Forces)
  always_ff @(posedge clk) tc <= {8{!(dsc.un ? dsc.z8 : dsc.tl[0])}};
  logic tp;                                    // the pixel itself is clear or not (else the byte which found it)
  always_ff @(posedge clk) tp <= !dsc.un && dsc.tl[1];
  always_ff @(posedge clk) dv_mul <= !dsc.un && dsc.tl[3];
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
  tetrium_pum #(.DW(9))  u_bt  (.clk, .we(b_we && bbe[0]), .waddr(bwa), .wdata({mdat[7:0] != tc, bwd[7:0]}), .raddr(xl_t), .rdata(bt_rq));
  tetrium_pum #(.DW(8))  u_ba  (.clk, .we(b_we && bbe[0]), .waddr(bwa), .wdata(bwd[7:0]), .raddr(xa_b), .rdata(ba_q));
  tetrium_pum #(.DW(9))  u_bw0 (.clk, .we(b_we && bbe[0]), .waddr(bwa), .wdata({bas || (tp ? mdat[7:0] != tc : lq3.ne), bwd[7:0]}),   .raddr(xw_b), .rdata(w_b[8:0]));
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
`ifdef PU_DIV
    if (x.a_ds[0]) a_a = d_st; if (x.a_ds[1]) a_a = d_sp;      // (from the divider: packed texture position, its step)
`endif
`ifdef PU_BIG
    if (&x.a_ds) a_a = sr;                     // (a constant worked out before the loop: what was rotated in the clock before)
`endif
    if (x.a_dk && x.a_bf) a_a[7:0] = 8'd0;
    a_b = ka_q;
    if (x.a_x)  a_b = {gq[31:8], gq[7:0] & {{2{!x.a_bf}}, {6{!x.a_bf && !x.a_sel}}}};
    if (x.a_t8) a_b[7:0] = (x.a_bf && lq3.v) ? mdat[7:0] : ba_q;
`ifdef PU_DIV
    if (x.a_ds != 2'd0) a_b = '0;
`endif
    a_b ^= {32{x.a_sub}};
`ifdef PU_BIG
    begin logic gb;                            // (between bits 7 and 8 a place which passes the carry on, or not)
      {a_lo[16:8], gb, a_lo[7:0]} = {1'b0, a_a[15:8], !x.a_h8, a_a[7:0]} + {1'b0, a_b[15:8], 1'b0, a_b[7:0]} + 18'(x.a_ci ? cy ^ x.a_sub : x.a_sub);
    end
`else
    a_lo = {1'b0, a_a[15:0]} + {1'b0, a_b[15:0]} + 17'(x.a_ci ? cy ^ x.a_sub : x.a_sub);
`endif
    a_hi = {1'b0, a_a[31:16]} + {1'b0, a_b[31:16]} + 17'(a_lo[16]);
    a_y  = {x.a_h ? a_a[31:16] : a_hi[15:0], a_lo[15:0]};
    a_c  = (x.a_h ? a_lo[16] : a_hi[16]) ^ x.a_sub;
  end
  assign gr_n = u.a_k[2:0];
  assign need_g = qs1 == Q_PRO && u.a_v && u.a_x;
  assign gr_es = u.a_es;
  always_ff @(posedge clk) if (en) gq <= gr_d;
  assign ev_t = (flt_k || alias_k || dv_k) ? k_t : es_t;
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
    if (take) cy <= 1'b0;
    if (awr && xlp && ok(xa_t) && x.a_t != 2'd0)
      fl <= {(a_a[31] ^ a_y[31]) & (a_b[31] ^ a_y[31]), a_y[31] && !dsc.z8, a_y[7:0] == 8'd0 && (dsc.z8 || a_y[31:8] == 24'd0), a_a[4] ^ a_b[4] ^ a_y[4] ^ (x.a_sub || x.a_t == 2'd2), ~^a_y[7:0], x.a_t == 2'd2 ? cy : a_c};   // (DEC: the carry of the addition before it, which the program keeps; else there is none)
  end

  // ------------------------------------------------------------ perspective: two divides a turn (tetrium_pudiv)
`ifdef PU_DIV
  logic d_bad;
  wire  d_wr = awr && xlp && ok(xa_t);
  tetrium_pudiv u_div (.clk, .rst(ev_rst || take), .en, .go_w(d_wr && x.a_dv == 2'd1), .go_u(d_wr && x.a_dv == 2'd2), .go_v(d_wr && x.a_dv == 2'd3),
      .mul(dv_mul), .d(a_y), .t(xa_t), .old_u(en && lq3.v && lq3.q == 2'd1), .old_v(en && lq3.v && lq3.q == 2'd2), .old(mdat[31:0]), .ht(xs_t[1:0]), .hv(x.s_q[1]),
      .st(d_st), .sp(d_sp), .qo(d_qo), .bad(d_bad), .bad_t(dv_t));
  assign dv_k = d_bad && ok(dv_t);
`else
  assign dv_k = 1'b0; assign dv_t = '0; assign d_st = '0; assign d_sp = '0; assign d_qo = '0;
`endif

  // ------------------------------------------------------------ rotate, mask, add the piece before
  logic [31:0] sr, s_a, s_m;
  logic [4:0]  s_n;
  always_comb begin
    s_a = (x.s_fw && ar_v) ? ar : vs_q;
`ifdef PU_DIV
    if (x.s_q != 2'd0) s_a = d_qo;
`endif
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
  wire  [3:0]  dr4 = {w_b[35], w_b[26], w_b[17], w_b[8]};
  logic [7:0]  lh [4];                          // the byte drawn last, after each turn (Witchaven: stays in AL, and not every turn draws)
  always_ff @(posedge clk) if (en) mdq <= {mdat[7:0] != tc, mdat[7:0]};
  always_comb begin
    case (x.l_b)
      2'd0:    l_x = '0;
      2'd1:    l_x = x.l_fw ? sr : xm_q;
      2'd2:    l_x = (x.l_fw && ar_v) ? ar : vl_q;
      default: l_x = hb;
    endcase
    l_t = (x.l_tf && !xlp) ? {1'b1, w_b[35], w_b[26], w_b[17], w_b[8], 4'd0} :   // (behind the loop: which pixels were drawn)
          (x.l_tf && x.l_te) ? {mdat[7:0] != tc, mdat[7:0]} : x.l_tf ? mdq : bt_rq;      // (a byte just loaded, one a clock old)
    if ((x.l_te || (x.l_tf && xlp)) && x.l_b != 2'd3 && !x.l_dk) l_x[7:0] = l_t[7:0];
`ifdef PU_BIG
    if (!xlp && x.l_h) l_x[7:0] = lh[xl_tn[1:0]];
    else if (!xlp && x.l_tf && x.l_ln == 2'd1) l_x[7:0] = {4'd0, dr4};
    else if (!xlp && x.l_tf && x.l_ln == 2'd2) l_x[8:0] = {dr4, 5'd0};
`endif
    if (x.l_h) l_x[31:16] = 16'd0;
    l_y = l_x + ((x.l_b == 2'd3) ? {21'd0, x.l_to, x.l_tn, x.l_k} : kl_q);
  end
  // the load's way to its data
  lq_t lq0, lq1, lq2;
  logic       wq0, wq1, wq2, wq3;
  logic [3:0] wt0, wt1, wt2, wt3;
  always_ff @(posedge clk) begin
    if (en) begin
      l_aq <= l_y;
      lq0 <= '{v: xlv && !(x.l_gw && !x.l_dk) && (!xlp || ok(xl_tn)), lp: xlp, t: xl_tn, d: x.l_dk ? (x.l_dk && x.l_gw) ? {2'd0, x.l_d} : {x.l_ln[1] & x.l_sz, x.l_ln[0] & x.l_sz, x.l_d} : xl_w, ln: x.l_ln, sz: x.l_sz, dk: x.l_dk, dr: (x.l_dk && x.l_gw), ne: l_t[8], ck: x.l_b == 2'd3 && x.l_tf && !x.l_te && x.l_dk, dd: x.l_b == 2'd3 && x.l_te && !x.l_tf, cz: x.l_b == 2'd3 && x.l_te && x.l_tf && x.l_dk, zz: !xlp && x.l_b == 2'd0 && x.l_te && x.l_tf && x.l_dk, q: x.l_q};
      lq1 <= lq0; lq2 <= lq1; lq3 <= lq2;
    end
    if (ev_rst || (en && ev_abort)) begin lq0.v <= 1'b0; lq1.v <= 1'b0; lq2.v <= 1'b0; lq3.v <= 1'b0; end
  end

  assign l_v  = xlv && !(x.l_gw && !x.l_dk) && (!xlp || ok(xl_tn)) && !ev_abort;
  assign l_a  = l_y;
  assign l_sz = x.l_sz;
  assign l_wr = !xlp && x.l_b == 2'd0 && !x.l_tf;
  assign gw_v = xlv && x.l_gw && !x.l_dk && !ev_abort;
  assign gw_n = x.l_d;
  assign gw_d = (x.l_b == 2'd3) ? {w_b[34:27], w_b[25:18], w_b[16:9], w_b[7:0]} : l_y;
  // constants: a dword, or a byte into one of four lanes; from a register (a_dk)
  wire        kmw = (en && lq3.v && lq3.dk && !lq3.dr && !lq3.ck && lq3.q == 2'd0) || bt_k;
  wire        kas = xav && x.a_dk && (!xlp || ok(xa_t));          // (address and data don't wait for EN, which is late: only the write does)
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
  logic [19:0] pg [4], ph [4];
  logic [3:0]  pgv, phv;
  always_comb begin
    w_x = (x.w_fw && ar_v) ? ar : vw_q;
    if (x.w_o == 3'd7) w_x = '0;
    w_y = w_x + kw_q;
  end
  wire wok = xwv && (!xlp || ok(xw_tn)) && !(ns && xlp && !past && xw_tn == 4'd0);
  always_ff @(posedge clk) begin
    if (en) begin
      if (wok && (x.w_sz == 2'd3) && x.w_m) begin ph[xw_tn[1:0]] <= w_y[31:12]; phv[xw_tn[1:0]] <= 1'b1; end
      if (wok && (x.w_sz == 2'd3) && !x.w_m) begin pg[xw_tn[1:0]] <= w_y[31:12]; pgv[xw_tn[1:0]] <= 1'b1; end
      if (!xlp) begin pgv <= '0; phv <= '0; end
      wq0 <= w_v && xlp; wq1 <= wq0; wq2 <= wq1; wq3 <= wq2; wt0 <= xw_tn; wt1 <= wt0; wt2 <= wt1; wt3 <= wt2;
    end
    if (ev_rst || (en && ev_abort)) begin wq0 <= 1'b0; wq1 <= 1'b0; wq2 <= 1'b0; wq3 <= 1'b0; end
  end
  assign w_v  = wok && !(x.w_sz == 2'd3) && |w_be && !ev_abort;
  assign w_a  = w_y;
  assign w_d  = x.w_sr ? sr : {w_b[34:27], w_b[25:18], w_b[16:9], w_b[7:0]};
  assign w_be = (x.w_sz == 2'd0) ? {3'd0, !x.w_m || w_b[8]} : (x.w_sz == 2'd1) ? 4'b0011 : x.w_m ? {w_b[35], w_b[26], w_b[17], w_b[8]} : 4'b1111;
`ifdef PU_BIG
  always_ff @(posedge clk) begin
    if (baw) lh[xa_t[1:0]] <= a_y[7:0];
    else if (en && wok && xlp && x.w_m && x.w_sz == 2'd0) lh[xw_tn[1:0]] <= w_b[8] ? w_b[7:0] : lh[xw_tn[1:0] - 2'd1];
  end
`endif
  // a load from a page that is being drawn on: no overlapping turns here, the CPU goes on alone
  logic al_q;
  logic [3:0] al_t;
  always_ff @(posedge clk) begin
    if (en) begin
      al_q <= lq0.v && lq0.lp && ((pgv[0] && l_aq[31:12] == pg[0]) || (pgv[1] && l_aq[31:12] == pg[1]) || (pgv[2] && l_aq[31:12] == pg[2]) || (pgv[3] && l_aq[31:12] == pg[3]) ||
              (phv[0] && l_aq[31:12] == ph[0]) || (phv[1] && l_aq[31:12] == ph[1]) || (phv[2] && l_aq[31:12] == ph[2]) || (phv[3] && l_aq[31:12] == ph[3]));
      al_t <= lq0.t;
    end
    if (ev_rst) al_q <= 1'b0;
  end
  wire   flt_w   = fltw && wq3 && ok(wt3);
  assign flt_k   = flt_w || (flt && lq3.v && lq3.lp && ok(lq3.t));
  assign alias_k = al_q && ok(al_t);
  assign k_t     = flt_w ? wt3 : flt_k ? lq3.t : alias_k ? al_t : dv_t;
  // What the program takes for granted, checked before its first store: the code's first bytes are still those, a constant's low byte
  // is zero, a register has the value the turn before would have left (the add's result against the rotated one)
  logic  gd_v, bad_h;
  always_ff @(posedge clk) begin
    if (en) begin
      gd_v  <= xav && !xlp && qs2 == Q_PRO && x.a_t == 2'd2;
      bad_h <= (lq3.v && lq3.ck && (((mdat ^ fv[31:0]) & fm[31:0]) != 32'd0)) || (lq3.v && lq3.cz && mdat[7:0] != 8'd0) || (lq3.v && lq3.zz && mdat != 32'd0) || (lq3.v && lq3.q != 2'd0 && mdat[11:0] != 12'd0 && !dv_mul) || (gd_v && ar != sr) || (xav && !xlp && x.a_es && !gr_eok);
    end
    if (ev_rst || (en && ev_abort)) begin gd_v <= 1'b0; bad_h <= 1'b0; end
  end
  assign ev_abort = (bad_h || (ev_kill && nh) || (flt && lq3.v && !lq3.lp && (qs == Q_PRO || qs == Q_LOOP)) || (ev_kill && !past && ev_t == 4'd0));
  assign ev_kill = (qs == Q_LOOP || qs == Q_EPI) && (flt_k || alias_k || dv_k);   // also just behind the loop: the last turn's store may still fault
`ifdef PUDBG
  // what happened, counted per program: starts, ends, back to the head, aborts (head, fault, alias), loops forgotten, found, misses
  int dc [32][8]; int dn_ = 0, fl_ = 0, fc_ = 0;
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
  logic [PW-1:0] sp_r;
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

`ifdef PU_DIV
// Perspective: q = trunc(dividend * 16 / divisor) for two dividends a turn (u, v) with one divisor, two quotient bits a clock, exactly
// what IDIV gives (magnitudes are divided, the sign comes last).  34 clocks for both; they run on when the unit waits.  A divisor
// of 0 or a quotient beyond 32 bits: bad, the turn is the CPU's, which raises the fault.
// Out of the quotients of this turn (q) and the one before (p): the packed texture position {v[21:6], u[21:6]} of q << 12 at the
// turn's start, and its step a pixel, the difference / 16 as packed halves.  Each turn's quotients are kept for four turns.
module tetrium_pudiv (
    input  logic        clk, rst, en,
    input  logic        mul,                   // times w / 65536 instead of divided by w: the factor comes last
    input  logic        go_w, go_u, go_v,      // d is the divisor, the first, the second dividend
    input  logic [31:0] d,
    input  logic [3:0]  t,
    input  logic        old_u, old_v,          // the quotients in front of turn 0, from memory
    input  logic [31:0] old,
    input  logic [1:0]  ht,                    // a turn's quotient, as the game keeps it
    input  logic        hv,
    output logic [31:0] st, sp, qo,
    output logic        bad,
    output logic [3:0]  bad_t
);
  logic [31:0] w, n_u, n_v, dv, rm, q, fq;
  logic        pu, pv, run, sw, neg, sel, er, fv, fneg, fsel, fer;
  logic [3:0]  ct, tu, tr, ft;
  logic [31:0] uc, vc, up, vp;
  logic [63:0] h;
  // (a product: the factor is there, one clock for each of its registers, the second one behind the first)
  logic signed [31:0] ma, mb;
  logic signed [63:0] mp, mr;
  logic        m0, m1, m2, m3, m4;
  always_ff @(posedge clk) begin
    ma <= m0 ? n_u : n_v; mb <= w; mp <= ma * mb; mr <= mp;
    m0 <= go_w && mul && !rst; m1 <= m0 && !rst; m2 <= m1 && !rst; m3 <= m2 && !rst; m4 <= m3 && !rst;
  end
  logic [3:0]  tw;                           // (the turn whose factor it is)
  wire         ld  = (pu || pv) && (!run || ct == 4'd15);
  wire  [31:0] n   = pu ? n_u : n_v;
  wire  [31:0] na  = n[31] ? -n : n;
  logic [31:0] r1, r2;
  logic [32:0] s1, s2;
  logic [1:0]  qb;
  always_comb begin
    r1 = {rm[30:0], q[31]};                    // (rm < dv: what leaves at the top counts in the compare)
    s1 = {1'b0, r1} - {1'b0, dv};
    qb[1] = rm[31] || !s1[32];
    if (qb[1]) r1 = s1[31:0];
    r2 = {r1[30:0], q[30]};
    s2 = {1'b0, r2} - {1'b0, dv};
    qb[0] = r1[31] || !s2[32];
    if (qb[0]) r2 = s2[31:0];
  end
  wire [31:0] val  = fneg ? -fq : fq;
  wire        ferr = fer || (fq[31] && !(fneg && fq[30:0] == 31'd0));
  always_ff @(posedge clk) begin
    if (go_w) begin w <= d; if (mul) tw <= t; end
    if (go_u) begin n_u <= d; tu <= t; end
    if (go_v) n_v <= d;
    if (ld) begin
      if (pu) begin dv <= w[31] ? -w : w; sw <= w[31]; tr <= tu; end
      neg <= n[31] ^ (pu ? w[31] : sw); sel <= !pu; rm <= {28'd0, na[31:28]}; q <= {na[27:0], 4'd0}; ct <= '0;
    end else if (run) begin rm <= r2; q <= {q[29:0], qb}; ct <= ct + 4'd1; end
    if (run && ct == 4'd0) er <= (dv[31:4] == '0) && (rm[3:0] >= dv[3:0]);
    fq <= {q[29:0], qb}; fneg <= neg; fsel <= sel; fer <= er; ft <= tr;
    if (fv && !fsel) begin up <= uc; uc <= {12'd0, val[19:0]}; end
    if (fv && fsel)  begin vp <= vc; vc <= {12'd0, val[19:0]}; end
    if (m3) begin up <= uc; uc <= mr[47:16]; end
    if (m4) begin vp <= vc; vc <= mr[47:16]; end
    if (old_u) uc <= mul ? old : {12'd0, old[31:12]};
    if (old_v) vc <= mul ? old : {12'd0, old[31:12]};
    if (fv && ferr && !bad) bad_t <= ft;
    pu <= (go_u && !mul) || (pu && !ld); pv <= (go_v && !mul) || (pv && !(ld && !pu));
    run <= ld || (run && ct != 4'd15); fv <= run && ct == 4'd15;
    bad <= (fv && ferr) || (bad && !en);
    if (rst) begin pu <= 1'b0; pv <= 1'b0; run <= 1'b0; fv <= 1'b0; bad <= 1'b0; end
  end
  // (a turn's two results, as the game keeps them: 20 bits, or whole products)
  wire  [31:0] oq = mul ? old : {12'd0, old[31:12]};
  tetrium_mlab #(.AW(2), .DW(64)) u_h (.clk, .we((fv && fsel) || m4 || old_v), .waddr(old_v ? 2'd3 : m4 ? tw[1:0] : ft[1:0]), .wdata({old_v ? oq : m4 ? mr[47:16] : {12'd0, val[19:0]}, uc}), .raddr(ht), .rdata(h));
  wire  [13:0] su = uc[13:0] - up[13:0], sv = vc[13:0] - vp[13:0];
  wire  [25:0] du = uc[25:0] - up[25:0], dw = vc[25:0] - vp[25:0];
  assign st = mul ? {up[21:6], vp[21:6]} : {vp[9:0], 6'd0, up[9:0], 6'd0};
  assign sp = mul ? {du[25:10], dw[25:10]} : {sv, 2'd0, su, 2'd0};
  assign qo = mul ? (hv ? h[63:32] : h[31:0]) : {hv ? h[51:32] : h[19:0], 12'd0};
endmodule
`endif
