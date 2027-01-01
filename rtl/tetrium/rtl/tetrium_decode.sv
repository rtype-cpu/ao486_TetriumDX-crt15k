// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 ZbuntowanyKamulec
// Tetrium decode stage (D)
//  * 4-entry shift-register queue of 8-byte fetch blocks: the head blocks are
//    always registers q[0], q[1], ... (no read-pointer mux)
//  * instruction length from the per-byte predecode stored in the I-cache
//    (tetrium_pdec.svh: mode independent; the operand / address size selects),
//    everything else in the BRAM microcode ROM indexed by page / opcode
//    (+mod3, +reg for group opcodes; protected mode and I/O with the permission check
//    have sequences of their own: pm_ent / io_ent)
//  * the instruction pointer is not tracked here: every block carries the IP of its
//    first byte, so the IP of the current byte is block_ip + offset (the code segment
//    base need not be a multiple of 8)
//  * prefixes (segment, 66, 67, LOCK, REP) and the 0F escape are consumed one
//    per cycle; a prefix / escape right after an instruction is consumed together
//    with it (skip: caught with the instruction in front, its state kept in sk_*);
//    the instruction proper is opcode, modrm, SIB, displacement, immediate: 1 to
//    11 bytes, over up to three blocks
//  * microsequencer: multi-uop instructions loop on the ROM 'next' field
//  * two stages: D1 finds instruction boundaries (queue, prefixes, length,
//    prediction checks) and catches the instruction in the instruction register
//    (IR: byte window, length fields, prefix state, IPs); D2 decodes the fields,
//    the A-stage selects and the dispatch address from IR and issues to A1.
//    D1 keeps going while A1 sequences a multi-uop instruction.
`ifndef UCODE_FILE
`define UCODE_FILE "ucode_rom.hex"
`endif
import tetrium_pkg::*;
module tetrium_decode #(
    parameter bit HAS_FPU = 1'b0       // x87: ESC dispatches to the FPU sequences (see below)
) (
    input  logic        clk,
    input  logic        rst,
    input  logic        cs_d,          // default operand / address size of the code segment (1 = 32 bit)
    input  logic        pm,            // protected mode (CR0.PE, not V86): protected-mode dispatch (pm_ent)
    input  logic        fpnm,          // CR0.EM or TS: ESC takes the #NM entry (D8-DF) even with an FPU
    input  logic        fzok,          // fused pixels allowed (no single step, no breakpoints)
    input  logic [31:12] clp,         // the page of the code segment limit: no pairs in it
    input  logic        prok,          // pairs allowed (tetrium_pair.svh)
    input  logic [7:0]  q_np,          // pair hints of the block, and their update
    output logic        np_we,
    output logic [9:0]  np_a,
    output logic [7:0]  np_d,
    output logic [52:0] c_rid,         // the rider of the instruction in A (rider_t)
    input  logic        iochk,         // I/O instructions check the permission bitmap (CPL > IOPL, V86)
    // block queue from fetch
    input  logic        q_push,
    input  logic [63:0] q_data,
    input  logic [95:0] q_pd,      // per-byte predecode from the I-cache (pdec), 12 bits / byte
    input  logic [2:0]  q_s,
    input  logic [2:0]  q_e,
    input  logic        q_pt,
    input  logic [31:0] q_ptgt,
    input  logic [31:0] q_ip,
    input  logic [3:0]  q_bid,
    output logic        q_full,
    // front-end flush (registered by the core)
    input  logic        flush_front,   // clear queue
    input  logic        kill_a,        // uop in A (and sequence) is killed
    // inject a microcode sequence (interrupt / exception entry, E micro-jump): entry id,
    // instruction context (immediate: the vector; restart IP, next IP, operand size)
    input  logic        inject,
    input  logic [4:0]  inject_id,
    input  logic [31:0] inject_imm,
    input  logic [31:0] inject_ips,
    input  logic [31:0] inject_ipn,
    input  logic        inject_os32,
    input  logic [7:0]  inject_op,
    input  logic        inject_int,    // interrupt / exception delivery (not an instruction)
    input  logic        inject_ecv,    // the delivery pushes an error code
    input  logic [4:0]  inject_cnt,    // micro-loop count
    output logic        c_ecv,
    // A stage handshake
    input  logic        hold_a,        // (agu's copy for the A registers / ROM)
    input  logic        hold_a_l,      // (agu's copy for D1: IR capture, position / prefix state)
    input  logic        a_repkill,     // A kills a REP iteration (CX==0)
    output logic        a_valid,
    output logic        a_vld_eff,
    output logic        a_last,        // uop in A ends the instruction
    output logic [AF_BITS-1:0] a_af,
    output logic [45:0] a_sel,         // predecoded A-stage operand selects (tetrium_asel.svh)
    output logic [UW_BITS-1:0] a_uw,
`ifdef UCOV
    output logic [ROM_AW-1:0] a_upc,  // ROM address of a_uw (microcode coverage, testbench)
`endif
    // instruction context for A
    output logic [7:0]  c_op,
    output logic        c_pg,          // 0F page opcode
    output logic [7:0]  c_modrm,
    output logic [31:0] c_disp,
    output logic [31:0] c_imm_o,
    output logic [31:0] c_ip_start,    // first prefix
    output logic [31:0] c_ip_nx,       // IP of the next instruction
    output logic [1:0]  c_rep,         // [1]=present [0]=F3
    output logic        c_os32,        // operand size 32
    output logic        c_as32,        // address size 32
    output logic        c_lock,
    output logic        c_ud,          // invalid form (bad LOCK, reserved modrm.reg): raises #UD
    output logic [2:0]  c_sreg,
    output logic        c_pt,
    output logic [31:0] c_ptgt,
    output logic [3:0]  c_bid,         // predictor snapshot id of the block holding the last byte
    output logic        c_inj,
    output logic        c_fzp,         // first pixel of a pair of fused pixels
    output logic        c_fo,          // piece of the original Doom's loops (c_op: which)
    output logic [124:0] c_dk,       // piece of Build's loops (tetrium_dk.svh, dk_t)
    input  logic        fz_al,         // the pair's second texel is written by the first pixel: the second starts over
    output logic [5:0]  c_srdm,        // segment registers read as E operands (interlocked in A)
    // a bad prediction (a predicted-taken end inside the instruction or on a prefix): no uop, A
    // refetches from c_ip_start and drops the BTB entry of the byte before c_ip_nx (block c_bid)
    output logic        a_bad,
    output logic        q_empty,
    output logic        d_starve       // nothing to issue: no instruction caught or complete in the queue
);
  // effective-address selects and segment of the instruction in progress (the A selects of
  // its later uops are decoded from them)
  logic        c_sovr_v;
  logic [2:0]  c_sovr;
  logic [3:0]  c_eab;          // base register {valid, number}
  logic [4:0]  c_eai;          // index register {AL, valid, number}
  logic [1:0]  c_eas;          // index scale
  logic        c_dss;          // default segment SS (else DS)
`include "ucode_class.svh"
`include "ucode_disp.svh"
`include "tetrium_asel.svh"
`include "tetrium_pdec.svh"
`include "tetrium_pair.svh"
`include "tetrium_dk.svh"


  // ------------------------------------------------------------ block queue (shift register)
  logic [63:0] qd   [4];
  logic [2:0]  qs   [4];
  logic [2:0]  qe   [4];
  logic        qpt  [4];
  logic [3:0]  hbid;         // predictor snapshot id of q[0] (fetch numbers the blocks in sequence)
  logic [8*PDW-1:0] qpd [4]; // per-byte predecode
  logic [7:0]  qnp [4];      // hints: the instruction at this byte does not pair with the next one
  logic [2:0]  cnt;
  assign q_full  = (cnt == 3'd4) && !cb && !big;    // (a block is popped this cycle: room for one)
  assign q_empty = (cnt == 3'd0);

  // eoff: position of the next byte to decode, relative to q[0]: {block, offset}.
  // Block 1: q[0] is consumed: it is shifted out this cycle (pop comes straight from the
  // register) while decoding continues in q[1].  Block 2 (big): pop only.
  // As long as the block is not there yet, the offset follows q_s, the start offset of the
  // block fetch pushes next (0, or where a predicted / redirected branch lands); so a flush
  // only has to empty the queue.
  (* max_fanout = 24 *) logic [4:0]  eoff;
  wire         big   = eoff[4];
  wire         cb    = eoff[3];                 // current block 0/1
  wire  [2:0]  off   = eoff[2:0];
  wire         pop   = (cb || big) && (cnt != 3'd0);
  wire         pop2  = big && (cnt != 3'd0);    // blocks 0 and 1 are consumed: both go at once
  wire  [2:0]  npop  = {1'b0, pop2, pop && !pop2};
  wire         blkv  = cb ? (cnt >= 3'd2) : (cnt != 3'd0);   // block cb present
  wire         hv    = blkv && !big;
  wire         nbv   = cb ? (cnt >= 3'd3) : (cnt >= 3'd2);   // next block present
  wire         n2v   = cb ? (cnt == 3'd4) : (cnt >= 3'd3);   // the one after it
  wire         b3    = big && cb;               // block 3 (behind a fused pixel): pop only
  wire  [2:0]  cb_e  = cb ? qe[1]  : qe[0];
  wire         cb_pt = cb ? qpt[1] : qpt[0];
  // after a predicted-taken branch: the start of the block after the one it ends in
  wire  [2:0]  nb_s  = !nbv ? q_s : cb ? qs[2] : qs[1];
  wire  [2:0]  n2_s  = !n2v ? q_s : cb ? qs[3] : qs[2];
  wire  [4:0]  n_eoff_t = cb_pt ? {2'b01, nb_s} : {2'b10, n2_s};
  // nothing consumed
  wire         posv  = b3 ? (cnt == 3'd4) : big ? (cnt >= 3'd3) : blkv;
  wire  [4:0]  n_eoff_p = {1'b0, b3 && (cnt != 3'd0), posv ? off : q_s};

  // D1: 12-byte window starting at eoff (11 caught in IR; byte 11: a skipped prefix)
  // (a two-stage shifter: 4-byte steps, then bytes; one 4:1 multiplexer = one 6-input LUT each)
  logic [7:0] fw [16];          // (12 to 15: only for the pieces of Doom's and Build's loops)
  always_comb begin
    logic [255:0] four;
    logic [151:0] fwa;
    four = {qd[3], qd[2], qd[1], qd[0]};
    case (eoff[3:2])
      2'd0:    fwa = four[0   +: 152];
      2'd1:    fwa = four[32  +: 152];
      2'd2:    fwa = four[64  +: 152];
      default: fwa = four[96  +: 152];
    endcase
    for (int k = 0; k < 16; k++)
      case (eoff[1:0])
        2'd0:    fw[k] = fwa[k*8      +: 8];
        2'd1:    fw[k] = fwa[k*8 + 8  +: 8];
        2'd2:    fw[k] = fwa[k*8 + 16 +: 8];
        default: fw[k] = fwa[k*8 + 24 +: 8];
      endcase
  end
  wire [7:0] f0 = fw[0];

  // ------------------------------------------------------------ prefix state
  // pr_*: registers; the prefixes of an instruction issued in the previous cycle (iss_q, also
  // set by a flush) are dropped one cycle late, so the issue decision does not reach the prefix
  // registers.  pfx_*: the effective prefix state.
  // skq / sk_b: a prefix byte consumed in the previous cycle together with the
  // instruction (or prefix) in front of it (younger than the pr_* state)
  // Prefix / escape bytes are kept as 5 of their bits {6, 4, 3, 1, 0}, which tell them apart:
  //   26 2E 36 3E = 0ss10, 64 / 65 = 1000g, 66 = 10010, 67 = 10011, F0 = 11000, F2 / F3 = 1101r, 0F = 00111
  function automatic logic [4:0] pcode(input logic [7:0] b); pcode = {b[6], b[4], b[3], b[1], b[0]}; endfunction
  function automatic logic pc66(input logic [4:0] c); pc66 = c[4] && !c[3] && c[1] && !c[0]; endfunction
  function automatic logic pc67(input logic [4:0] c); pc67 = c[4] && !c[3] && c[1] &&  c[0]; endfunction
  function automatic logic pc0f(input logic [4:0] c); pc0f = !c[4] && c[0];                   endfunction
  function automatic logic pcsg(input logic [4:0] c); pcsg = c[4] ? (!c[3] && !c[1]) : !c[0]; endfunction
  function automatic logic [2:0] pcsr(input logic [4:0] c); pcsr = c[4] ? {2'b10, c[0]} : {1'b0, c[3:2]}; endfunction
  function automatic logic pclk(input logic [4:0] c); pclk = c[4] && c[3] && !c[1];           endfunction
  function automatic logic pcrp(input logic [4:0] c); pcrp = c[4] && c[3] &&  c[1];           endfunction
  logic        pr_sv, pr_os, pr_as, pr_lock, pr_0f, iss_q, fl_q, skq;
  logic [1:0]  pr_rep;
  logic [2:0]  pr_s;
  logic [4:0]  sk_b;
  logic [4:0]  pr_n;                                 // prefix / escape bytes consumed so far
  wire         pfx_sv   = (pr_sv   && !iss_q) || (skq && pcsg(sk_b));
  wire         pfx_os   = (pr_os   && !iss_q) || (skq && pc66(sk_b));
  wire         pfx_as   = (pr_as   && !iss_q) || (skq && pc67(sk_b));
  wire         pfx_lock = (pr_lock && !iss_q) || (skq && pclk(sk_b));
  wire [1:0]   pfx_rep  = (skq && pcrp(sk_b)) ? {1'b1, sk_b[0]} : pr_rep & {2{!iss_q}};
  wire [2:0]   pfx_s    = (skq && pcsg(sk_b)) ? pcsr(sk_b) : pr_s;
  wire [4:0]   pfx_n    = (pr_n & {5{!iss_q}}) + 5'(skq);
  wire         pg1  = pr_0f;                   // the byte at eoff is the second byte of a 0F opcode
  // effective sizes: eo_* = CS.D ^ pfx_* kept in registers (CS.D changes only with a flush;
  // the idle cycles after it reload them)
  (* max_fanout = 12 *) logic eo_os, eo_as;
  wire         os1  = eo_os;
  wire         as1  = eo_as;

  // ------------------------------------------------------------ length
  // The length of an instruction starting at each of the 16 positions of q[0..1] is prepared
  // in parallel from the stored predecode of its bytes p, p + 1, p + 2 (registers and the
  // prefix state only); eoff just selects one.  It is kept as
  //   len = 1 + la + lb + 4 * (l4d + l4i)
  // la: modrm + SIB + displacement mod 4 (0..3: 16-bit addressing has no SIB, 32-bit addressing no
  // 2-byte displacement; 0 without a modrm byte), l4d: a 4-byte displacement, lb + 4 * l4i: the
  // immediate.  So nothing is added here, and a table is selected by three 4:1 shifts (lsel).
  typedef struct packed {
    logic       praw;     // prefix / escape byte (any page)
    logic [1:0] la, lb;
    logic       l4d, l4i;
    logic [2:0] immc;
  } lf_t;
  // Both opcode pages are prepared; the page (pr_0f) is known late and selects last.
  lf_t lfp [16], lfq [16];     // one-byte opcodes; 0F page (praw: the same in both)
  always_comb begin
    logic [24*PDW-1:0] three;
    logic [191:0]      thrd;
    three = {qpd[2], qpd[1], qpd[0]};
    thrd  = {qd[2], qd[1], qd[0]};
    for (int p = 0; p < 16; p++) begin
      logic [PDW-1:0] a0, a1;
      logic [7:0] b1, b2;                           // modrm and SIB candidates
      logic       m, m2, ob, d5, d4;
      logic [2:0] ic, im, ic2;
      logic [1:0] ml;
      a0 = three[p*PDW +: PDW];
      a1 = three[(p+1)*PDW +: PDW];
      ob = thrd[p*8];                               // opcode bit 0 (group 3: ib / iz)
      b1 = thrd[(p+1)*8 +: 8];
      b2 = thrd[(p+2)*8 +: 8];
      m  = a0[2]; m2 = a0[6];
      ic = a0[5:3];
      ic2 = (a0[8:7] == 2'd1) ? 3'd1 : (a0[8:7] == 2'd2) ? 3'd3 : 3'd0;
      d5 = (b1[7:6] == 2'd0) && a1[9] && (b2[2:0] == 3'd5);       // SIB base 5 with mod 0
      case (ic)
        3'd1: im = 3'd1;
        3'd2: im = 3'd2;
        3'd3: im = os1 ? 3'd4 : 3'd2;
        3'd4: im = os1 ? 3'd6 : 3'd4;
        3'd5: im = as1 ? 3'd4 : 3'd2;
        3'd6: im = 3'd3;
        3'd7: im = (b1[5:4] != 2'b00) ? 3'd0 : !ob ? 3'd1 : os1 ? 3'd4 : 3'd2;
        default: im = 3'd0;
      endcase
      lfp[p].praw = a0[0] || a0[1];
      ml = as1 ? 2'd1 + 2'(a1[9]) + 2'(b1[7:6] == 2'd1) : (b1[7:6] == 2'd1) ? 2'd2 : a1[10] ? 2'd3 : 2'd1;
      d4 = as1 && (a1[11] || d5);
      lfp[p].la   = m ? ml : 2'd0;
      lfp[p].l4d  = m && d4;
      lfq[p].praw = lfp[p].praw;
      lfq[p].la   = m2 ? ml : 2'd0;
      lfq[p].l4d  = m2 && d4;
      lfq[p].lb   = (ic2 == 3'd1) ? 2'd1 : (ic2 == 3'd3 && !os1) ? 2'd2 : 2'd0;
      lfq[p].l4i  = (ic2 == 3'd3) && os1;
      lfq[p].immc = ic2;
      lfp[p].lb   = im[1:0];
      lfp[p].l4i  = im[2];
      lfp[p].immc = ic;
    end
  end
  lf_t       lf;
  assign     lf      = pg1 ? lfq[eoff[3:0]] : lfp[eoff[3:0]];
  wire       f1s     = (fw[1][7:6] != 2'd3) && (fw[1][2:0] == 3'd4);   // a modrm byte with a SIB byte (32-bit addressing)
  wire       l_pfx   = lf.praw && !pg1;          // prefix or escape: consumed alone
  wire       l_esc   = l_pfx && pc0f(pcode(f0));
  // one past the last byte, relative to block cb, without / with a skipped prefix
  wire [3:0] en_a    = {1'b0, off} + {2'd0, lf.la};
  wire [3:0] en_b    = en_a + {2'd0, lf.lb} + 4'd1, en_b1 = en_a + {2'd0, lf.lb} + 4'd2;     // (at most 14 / 15)
  wire [1:0] l4      = {lf.l4d && lf.l4i, lf.l4d ^ lf.l4i};
  wire [4:0] iend    = {{1'b0, en_b[3:2]}  + {1'b0, l4}, en_b[1:0]};
  wire [4:0] iend1   = {{1'b0, en_b1[3:2]} + {1'b0, l4}, en_b1[1:0]};

  // ------------------------------------------------------------ fused pixels
  // The texture loops of the Doom family (FastDoom, Heretic, Hexen) draw a pixel with six to
  // eight instructions of fixed bytes.  One is found here as a whole and goes on as one
  // instruction of 18 to 23 bytes (microcode: FZ_SEQ), with the same results in memory,
  // registers and flags.  When its first four bytes are at the head of the queue D1 waits until
  // the whole pattern could be there (fz_w) and takes it (fz_hit: into fp_*, from there to IR), or
  // gives up (fz_t) and decodes the first instruction alone.
  //   C1  01 CA  8A 04 1E  89 D3  8A 00  C1 EB 19  88 87 d32                      column, FastDoom
  //   C2  8A 04 1E  03 D1  8A 00  8B DA  C1 EB 19  88 87 d32                      column, Heretic / Hexen
  //   S1  8A 04 1E  0F A4 CB 16  8A 00  0F A4 CB 06  88 47 d8 | 88 87 d32  21 EB  01 D1    span, FastDoom
  //   S2  8A 04 1E  0F A4 CB 16  0F A4 CB 06  8A 00  23 DD  03 CA  88 47 d8 | 88 87 d32    span, Heretic / Hexen
  // Two of a kind in a row go as a pair (ir_fzp, ir_fz2; FZP_SEQ, FZC_SEQ): the first one also loads
  // the second one's texel into T1, in the cycles it waits for its own, and the second is one uop.
  // They stay two instructions: a flush between them starts over at the second pixel.  The first
  // one's store may hit the texel read ahead: the second is then fetched again (fz_al).  A fault of
  // that read is reported at the first pixel's address, before anything of it is done.
  logic [7:0] zw [23];
  always_comb begin
    logic [255:0] four;
    four = {qd[3], qd[2], qd[1], qd[0]};
    for (int k = 0; k < 16; k++) zw[k] = fw[k];
    for (int k = 16; k < 23; k++)                  // (block 0 only; written out: no adder in front of the multiplexer)
      case (off)
        3'd0:    zw[k] = four[(k    )*8 +: 8];
        3'd1:    zw[k] = four[(k + 1)*8 +: 8];
        3'd2:    zw[k] = four[(k + 2)*8 +: 8];
        3'd3:    zw[k] = four[(k + 3)*8 +: 8];
        3'd4:    zw[k] = four[(k + 4)*8 +: 8];
        3'd5:    zw[k] = four[(k + 5)*8 +: 8];
        3'd6:    zw[k] = four[(k + 6)*8 +: 8];
        default: zw[k] = four[(k + 7)*8 +: 8];
      endcase
  end
  logic       fz_t;
  logic [5:0] dk_s;                              // (the piece of Build's and Quake's loops expected next, below)
  wire        fo_w;                              // (see "Doom's rolled loops" below)
  wire        nb_pt  = cb ? qpt[2] : qpt[1];     // the next block / the one after it ends in a predicted-taken branch ...
  wire        n2_pt  = cb ? qpt[3] : qpt[2];
  wire  [2:0] nb_e   = cb ? qe[2]  : qe[1];      // ... where
  wire  [2:0] n2_e   = cb ? qe[3]  : qe[2];
  logic [2:0] fz_n;
  // the pixels found, on their way to IR (up to two; D1 goes on behind them)
  typedef struct packed { logic s; logic [2:0] off; logic [4:0] iend; logic [31:0] d; logic [3:0] b0; } fzp_t;
  fzp_t        fp0, fp1, fz_new;
  logic [1:0]  fp_n;
  logic        fp_2nd;         // the pixel taken last was the first of a pair: the next is its second
  wire         fp_v  = (fp_n != 2'd0);
  wire         fp_pr = fp_n[1] && !fp_2nd && (fp0.s == fp1.s);
  wire         ir_den;
  logic        sk_v;           // an instruction waits behind IR (see "D1 -> D2")
  wire         fp_go = fp_v && !sk_v && ir_den;   // (a pixel waits in fp0, not behind IR: the next one may still join it)
  wire         d_go  = !sk_v;  // D1 may take one: from a register, no stall gets into D1's loops
  wire        fz_pf = pfx_sv || pfx_os || pfx_as || pfx_lock || pfx_rep[1] || pg1 || !cs_d || !eo_os || !eo_as;
  wire        fz_c1 = ({fw[0], fw[1], fw[2], fw[3]} == 32'h01CA_8A04);
  wire        fz_c2 = ({fw[0], fw[1], fw[2], fw[3]} == 32'h8A04_1E03);
  wire        fz_cs = ({fw[0], fw[1], fw[2], fw[3]} == 32'h8A04_1E0F);
  wire        fz_w  = hv && fzok && !fz_t && !fz_pf && !cb_pt && (fz_c1 || fz_c2 || fz_cs);     // (one of these)
  // the pattern at off of block 0, and its last byte there with no predicted-taken end up to it
  logic       z_m, z_s;
  logic [31:0] z_d;
  always_comb begin
    logic c1, c2, s1, s2, e8, e32;
    c1  = fz_c1 && ({zw[4], zw[5], zw[6], zw[7], zw[8], zw[9], zw[10], zw[11], zw[12], zw[13]} == 80'h1E89_D38A_00C1_EB19_8887);
    c2  = fz_c2 && ({zw[4], zw[5], zw[6], zw[7], zw[8], zw[9], zw[10], zw[11], zw[12], zw[13]} == 80'hD18A_008B_DAC1_EB19_8887);
    // (the store's modrm byte: 14 (S1) or 18 (S2), a disp8 or disp32 after it)
    s1  = fz_cs && ({zw[4], zw[5], zw[6], zw[7], zw[8], zw[9], zw[10], zw[11], zw[12], zw[13]} == 80'hA4CB_168A_000F_A4CB_0688);
    s2  = fz_cs && ({zw[4], zw[5], zw[6], zw[7], zw[8], zw[9], zw[10], zw[11], zw[12], zw[13]} == 80'hA4CB_160F_A4CB_068A_0023) &&
          ({zw[14], zw[15], zw[16], zw[17]} == 32'hDD03_CA88);
    e8  = (zw[14] == 8'h47) && ({zw[16], zw[17], zw[18], zw[19]} == 32'h21EB_01D1);
    e32 = (zw[14] == 8'h87) && ({zw[19], zw[20], zw[21], zw[22]} == 32'h21EB_01D1);
    z_s = fz_cs;
    if (fz_cs && zw[7] == 8'h0F) begin
      z_m   = s2 && (zw[18] == 8'h47 || zw[18] == 8'h87);
      z_d   = {zw[22], zw[21], zw[20], zw[19]};
      if (!zw[18][7]) z_d[31:8] = {24{zw[19][7]}};
    end else if (fz_cs) begin
      z_m   = s1 && (e8 || e32);
      z_d   = {zw[18], zw[17], zw[16], zw[15]};
      if (!zw[14][7]) z_d[31:8] = {24{zw[15][7]}};
    end else begin
      z_m   = c1 || c2;
      z_d   = {zw[17], zw[16], zw[15], zw[14]};
    end
  end
  // (for each of the three lengths, which is known last: the position loop runs through here)
  logic [2:0] z_avk;
  logic [4:0] z_ek [3];
  always_comb
    for (int i = 0; i < 3; i++) begin
      logic [4:0] n, l;
      n = (i == 0) ? 5'd18 : (i == 1) ? 5'd20 : 5'd23;
      z_ek[i] = {2'd0, off} + n;
      l = {2'd0, off} + n - 5'd1;
      z_avk[i] = !qpt[0] && !qpt[1] && (cnt > {1'b0, l[4:3]}) &&
                 ((l[4:3] == 2'd2) ? (!qpt[2] || l[2:0] < qe[2]) : (!qpt[2] && (!qpt[3] || l[2:0] < qe[3])));
    end
  wire        z_23 = (zw[7] == 8'h0F) ? zw[18][7] : zw[14][7];
  wire        z_av = !fz_cs ? z_avk[0] : z_23 ? z_avk[2] : z_avk[1];
  // give up: a predicted-taken end among the blocks, or the blocks do not come (a fetch fault)
  wire        fz_x  = (cnt == 3'd4) || (cnt >= 3'd2 && qpt[1]) || (cnt >= 3'd3 && qpt[2]) || (fz_n == 3'd7);
  // (three pixels at most wait with IR's: the ids of their blocks and the queue's stay different)
  wire        fz_hit  = fz_w && !cb && z_m && z_av && !fp_n[1] && !(sk_v && fp_v);
  wire        fz_done = fz_w && !cb && fz_x && !(z_m && z_av);
  wire [4:0]  fz_end  = !fz_cs ? z_ek[0] : z_23 ? z_ek[2] : z_ek[1];    // (block 0)
  always_ff @(posedge clk) begin
    if (rst || flush_front || !(fz_w || fo_w)) fz_n <= 3'd0;
    else if (!(&fz_n)) fz_n <= fz_n + 3'd1;
    if (rst || flush_front) begin
      fp_n <= 2'd0; fp_2nd <= 1'b0;
    end else begin
      fp_n <= fp_n + {1'b0, fz_hit} - {1'b0, fp_go};
      if (fp_go) fp_2nd <= fp_pr;
    end
    if (!fp_v)         fp0 <= fz_new;
    else if (fp_go)    fp0 <= fp_n[1] ? fp1 : fz_new;
    if (!fp_n[1])      fp1 <= fz_new;
  end
  assign fz_new = {z_s, off, fz_end, z_d, hbid};

  // ------------------------------------------------------------ Doom's rolled loops
  // The original DOOM.EXE (its floors: FastDoom's planar modes too) draws two pixels a turn, the
  // instructions of both mixed and the step constants patched into the code.  A turn is taken in
  // pieces of 9 to 14 bytes that end where an instruction ends, one uop each (microcode: FO_*),
  // with the plain instructions between them.  A piece is captured like an instruction, from the
  // decode window; when its first bytes are there D1 waits for the rest or gives up (fz_t).
  // As with Build's loops below D1 only looks for one piece, the one behind the one taken last (fk);
  // one that went through D2 in plain instructions (fk_at) says which is next.  fo_on: Doom's pieces
  // are looked for, else Build's or Quake's (the last seen).
  //   W1 8B CD 81 C5 d32 88 07 C1 E9 19      MOV ECX,EBP  ADD EBP,d32  MOV [EDI],AL     SHR ECX,25
  //      8B D5 81 C5 d32 88 5F d8 C1 EA 19   MOV EDX,EBP  ADD EBP,d32  MOV [EDI+d8],BL  SHR EDX,25
  //      (the count also 26 or 16: Rise of the Triad)
  //   W2 8A 04 0E 81 C7 d32                  MOV AL,[ESI+ECX]  ADD EDI,d32
  //   S1 0F A4 E9 16 8A 33 0F A4 E9 06       SHLD ECX,EBP,22  MOV DH,[EBX]  SHLD ECX,EBP,6
  //      8A 33 0F A4 E9 16 0F A4 E9 06       the same with the load first
  //   S2 66 89 17 0F A4 EA 16 83 C7 02 0F A4 EA 06    MOV [EDI],DX  SHLD EDX,EBP,22  ADD EDI,2  SHLD EDX,EBP,6
  //   S3 81 C5 d32 81 E1 / E2 FF 0F 00 00    ADD EBP,d32  AND ECX / EDX,0FFFh
  // The turns: W1 (AL), W1 (BL), W2 and S1, S3, S2, S3.
  localparam int FK_A = 0, FK_B = 1, FK_2 = 2, FK_1 = 3, FK_3 = 4, FK_S = 5, FK_4 = 6;
  logic [6:0]  fk;                               // the piece expected (one-hot)
  logic        fo_on, fk_f;                      // (S1 with the load first)
  logic        pc_ok;                            // pieces are looked for at all (see pc_miss)
  logic [23:0] fk_p;                             // its first three bytes (S3: two)
  wire         fk_w1 = fk[FK_A] || fk[FK_B], fk_s3 = fk[FK_3] || fk[FK_4];
  wire   [7:0] fo_cnt = fk[FK_B] ? fw[13] : fw[12];
  wire         fo_c = (fo_cnt == 8'd25 || fo_cnt == 8'd26 || fo_cnt == 8'd16);
  wire         pc_en = hv && pc_ok && fzok && !fz_t && !fz_pf && !cb_pt;
  wire         fo_d  = pc_en && fo_on && ({fw[0], fw[1]} == fk_p[23:8]) && (fk_s3 || fw[2] == fk_p[7:0]);
  wire         dk_w;                             // (a piece of Build's loops, below)
  assign       fo_w  = fo_d || dk_w;
  // (enough of it to take it, and all of it: that is known in D2 only, see pc_miss)
  // (a floor's last pixel starts like S1: six bytes)
  wire         fo_m4 = fk_s3 ? (fw[6] == 8'h81 && (fw[7] == 8'hE1 || fw[7] == 8'hE2)) :
                       !fk[FK_1] || ({fw[4], fw[5]} == (fk_f ? 16'hE916 : 16'h8A33));
  wire         fo_m  = (fk[FK_A] && ({fw[3], fw[8], fw[9], fw[10], fw[11]} == 40'hC5_8807_C1E9) && fo_c) ||
                       (fk[FK_B] && ({fw[3], fw[8], fw[9], fw[11], fw[12]} == 40'hC5_885F_C1EA) && !fw[10][7] && fo_c) ||
                       (fk[FK_2] && ({fw[3], fw[4]} == 16'h81C7)) ||
                       (fk[FK_1] && ({fw[3], fw[4], fw[5]} == (fk_f ? 24'hA4_E916 : 24'h16_8A33)) && ({fw[6], fw[7], fw[8], fw[9]} == 32'h0FA4_E906)) ||
                       (fk_s3    && ({fw[6], fw[8], fw[9], fw[10], fw[11]} == 40'h81FF_0F00_00) && (fw[7] == 8'hE1 || fw[7] == 8'hE2)) ||
                       (fk[FK_S] && ({fw[3], fw[4], fw[5], fw[6], fw[7], fw[8], fw[9], fw[10], fw[11], fw[12], fw[13]} == 88'h0F_A4EA_1683_C702_0FA4_EA06));
  function automatic logic [4:0] fk_len(input logic [6:0] k);
    fk_len = ({5{k[FK_A]}} & 5'd13) | ({5{k[FK_B] | k[FK_S]}} & 5'd14) | ({5{k[FK_2]}} & 5'd9) | ({5{k[FK_1]}} & 5'd10) | ({5{k[FK_3] | k[FK_4]}} & 5'd12);
  endfunction
  function automatic logic [3:0] fk_ln1(input logic [6:0] k);     // (length - 1)
    fk_ln1 = ({4{k[FK_A]}} & 4'd12) | ({4{k[FK_B] | k[FK_S]}} & 4'd13) | ({4{k[FK_2]}} & 4'd8) | ({4{k[FK_1]}} & 4'd9) | ({4{k[FK_3] | k[FK_4]}} & 4'd11);
  endfunction
  function automatic logic [23:0] fk_pat(input logic [6:0] k, input logic f);
    fk_pat = ({24{k[FK_A]}} & 24'h8BCD81) | ({24{k[FK_B]}} & 24'h8BD581) | ({24{k[FK_2]}} & 24'h8A040E) | ({24{k[FK_S]}} & 24'h668917) |
             ({24{k[FK_1]}} & (f ? 24'h8A330F : 24'h0FA4E9)) | ({24{k[FK_3] | k[FK_4]}} & 24'h81C500);
  endfunction
  wire        dk_hit, dk_done;
  wire        dk_av;                             // (all bytes of the piece expected are there)
  wire        fo_hd   = fo_d && dk_av && fo_m4 && !fp_v;
  wire        fo_hit  = fo_hd || dk_hit;
  wire        fo_done = (fo_d && (dk_av ? !fo_m4 : !cb && fz_x)) || dk_done;
  wire [1:0]  fo_k    = (fk_w1 || fk[FK_S]) ? 2'd0 : fk_s3 ? 2'd2 : 2'd1;   // FO_ST, FO_RG, FO_LD

  // ------------------------------------------------------------ Build's loops
  // The drawing loops of Ken Silverman's Build engine as in Duke Nukem 3D 1.3D and Blood: walls (four
  // columns at once), floors (four pixels), walls and sprites with holes, sloped floors.  As above, a turn
  // is taken in pieces of 4 to 16 bytes (two to four instructions with at most one memory access), one uop
  // each; what A does for them is in tetrium_dk.svh.  n: a count, i: an immediate, d: a displacement.
  //   V1 C1 E9 n 8B DE 81 E3 i32          SHR ECX,n  MOV EBX,ESI  AND EBX,i
  //   V2 81 C2 i32 81 D6 i32              ADD EDX,i  ADC ESI,i
  //   V3 8A 9B d32 8B C5 C1 E8 n          MOV BL,[EBX+d]  MOV EAX,EBP  SHR EAX,n
  //   V5 8B DD C1 E1 10 81 E3 i32 80 C2 i8    MOV EBX,EBP  SHL ECX,16  AND EBX,i  ADD DL,i
  //   V6 8A 80 d32 80 D6 i8               MOV AL,[EAX+d]  ADC DH,i
  //   V7 8A 9B d32 81 D5 i32              MOV BL,[EBX+d]  ADC EBP,i
  //   V8L 89 8F d32 81 C7 i32 8B CE       MOV [EDI+d],ECX  ADD EDI,i  MOV ECX,ESI
  //   H1 89 1F C1 C0 n 25 i32             MOV [EDI],EBX  ROL EAX,n  AND EAX,i
  //   H2 81 EE i32 81 DA i32              SUB ESI,i  SBB EDX,i
  //   H3 83 EF i8 8A 88 d32               SUB EDI,i  MOV CL,[EAX+d]
  //   H4 8B C2 C1 C0 n 25 i32             MOV EAX,EDX  ROL EAX,n  AND EAX,i
  //   H5 8A 88 d32 8B C2 C1 C0 n (25 i32)     MOV CL,[EAX+d]  MOV EAX,EDX  ROL EAX,n  (AND EAX,i: H5L)
  //   H6 8A 99 d32 25 i32                 MOV BL,[ECX+d]  AND EAX,i
  //   H7 C1 E3 10 81 EE i32 81 DA i32     SHL EBX,16  SUB ESI,i  SBB EDX,i
  //   H8 8A 88 d32 8B C2 83 ED i8         MOV CL,[EAX+d]  MOV EAX,EDX  SUB EBP,i
  //   M1 8B C5 8B DE C1 E8 n C1 EB n      MOV EAX,EBP  MOV EBX,ESI  SHR EAX,n  SHR EBX,n
  //   M2 81 C5 i32 81 C6 i32              ADD EBP,i  ADD ESI,i
  //   M3 3C FF 12 D2 / 80 FB FF 12 D2     CMP AL / BL,FF  ADC DL,DL
  //   M4 8B C2 C1 E8 n C1 E3 10           MOV EAX,EDX  SHR EAX,n  SHL EBX,16
  //   M6 8A B8 d32 8B C1 C1 E8 n          MOV BH,[EAX+d]  MOV EAX,ECX  SHR EAX,n
  //   M7 81 C1 i32 8A 80 d32              ADD ECX,i  MOV AL,[EAX+d]
  //   M8 C0 E2 04 33 C0 81 C7 i32         SHL DL,4  XOR EAX,EAX  ADD EDI,i
  //   S1 C1 EB n 03 F1 C1 EA n 81 E3 i32  SHR EBX,n  ADD ESI,ECX  SHR EDX,n  AND EBX,i
  //   S2 03 F8 81 C5 i32                  ADD EDI,EAX  ADD EBP,i
  //   S3 8B 9C 24 d32 83 EC 04            MOV EBX,[ESP+d]  SUB ESP,4
  //   S4 8B DE 88 45 00 8B D7             MOV EBX,ESI  MOV [EBP],AL  MOV EDX,EDI
  // and of Quake: the depth values of a span (four pixels a turn), the lighting of a wall's texture
  //   D1 89 D0 01 DA C1 E8 n 89 D6        MOV EAX,EDX  ADD EDX,EBX  SHR EAX,n  MOV ESI,EDX
  //   D2 01 DA 81 E6 i32 09 F0 89 D5      ADD EDX,EBX  AND ESI,i  OR EAX,ESI  MOV EBP,EDX
  //   D3 89 07 01 DA C1 ED n 89 D6        MOV [EDI],EAX  ADD EDX,EBX  SHR EBP,n  MOV ESI,EDX
  //   D4 01 DA 81 E6 i32 09 F5            ADD EDX,EBX  AND ESI,i  OR EBP,ESI
  //   D5 89 6F d8 83 C7 i8                MOV [EDI+d],EBP  ADD EDI,i
  //   L1 8A 4E d8 88 F7 01 EA C1 C8 10    MOV CL,[ESI+d]  MOV BH,DH  ADD EDX,EBP  ROR EAX,16   (L6: 8A 0E)
  //   L2 88 F5 01 EA 8A A3 d32            MOV CH,DH  ADD EDX,EBP  MOV AH,[EBX+d]   (L7: no ADD, L4: no MOV CH)
  //   L3 89 47 d8 88 F7 01 EA 88 F5       MOV [EDI+d],EAX  MOV BH,DH  ADD EDX,EBP  MOV CH,DH
  // the wall and floor pixels (only this: the loop then waits for its ADC ESI,[ECX*4+d] / MOV AL,[ESI] anyway):
  //   W1 03 15 d32 19 C9                  ADD EDX,[d]  SBB ECX,ECX
  // Each loop runs its pieces in the same order every turn, so D1 only looks for one: the piece behind the
  // one taken last (dk_s, tetrium_dk.svh).  Plain instructions may lie between them.  An instruction pair
  // of each loop that went through D2 alone sets dk_s to the piece behind it (dk_at): so a loop is found
  // in its first turn, and again when it is entered elsewhere.  dk_s is a guess, the bytes decide.
  // With the first two bytes there (dk_w) D1 waits for the rest, and takes the piece if the first four are
  // right, else gives up (fz_t).  All its bytes together are compared on the way to IR: if the rest differs
  // it leaves D2 as a bad prediction (ir_bad: fetched again), and no piece is looked for until dk_at / fk_at
  // see a loop again, 64 clocks later at the earliest (pc_miss).
  logic [1:0]   dk_run;                          // a piece was just taken: 3 plain instructions without pairs
  wire  [127:0] dk_fw = {fw[0], fw[1], fw[2], fw[3], fw[4], fw[5], fw[6], fw[7], fw[8], fw[9], fw[10], fw[11], fw[12], fw[13], fw[14], fw[15]};
  wire  [127:0] dk_ok, dq_ok;                    // Build's pieces (0 to 31), Quake's (32 to 47)
  genvar dki;
  generate for (dki = 0; dki < 128; dki = dki + 1) begin : g_dk   // (one LUT per bit)
    localparam logic [127:0] T = dk_bit(dki);
    localparam logic [63:0] TB = {T[95:64], T[31:0]};
    localparam logic [31:0] TQ = {T[111:96], T[47:32]};
    assign dk_ok[dki] = TB[{dk_fw[dki], dk_s[4:0]}];
    assign dq_ok[dki] = TQ[{dk_fw[dki], dk_s[3:0]}];
  end endgenerate
  logic [3:0]  dk_n1;                            // (length - 1)
  logic [4:0]  dk_ln;                            // (length; both of Doom's piece when fo_on)
  logic [3:0]  dk_c;                             // (dk_cls, dk_md)
  wire  [4:0]  dk_ie = {2'd0, off} + dk_ln;
  wire  [4:0]  dk_l  = {2'd0, off} + {1'b0, dk_n1};      // its last byte is there, with no predicted-taken end up to it
  assign       dk_av = (dk_l[4:3] == 2'd0) || ((dk_l[4:3] == 2'd1) ? nbv && (!nb_pt || dk_l[2:0] < nb_e) : nbv && !nb_pt && n2v && (!n2_pt || dk_l[2:0] < n2_e));
  // (H5's flags are the rotation's: by 2 and more)
  wire         dk_m  = dk_s[5] ? &dq_ok : &dk_ok && (dk_s[4:0] != DS_H5[4:0] || |fw[10][4:1]);
  assign       dk_w    = pc_en && !fo_on && (dk_s[5] ? &dq_ok[127:112] : &dk_ok[127:112]);
  // (Quake's: and one bit each of bytes 6, 7 and 11.  A row's and a span's last turn start like D1, D2 and W1)
  wire         dk_m4   = dk_s[5] ? &{dq_ok[127:96], dq_ok[79], dq_ok[71], dq_ok[39]} : &dk_ok[127:96];
  assign       dk_hit  = pc_en && !fo_on && dk_av && dk_m4 && !fp_v;
  assign       dk_done = dk_w && (dk_av ? !dk_m4 : !cb && fz_x);
`ifdef SIM
  always_ff @(posedge clk) if (!rst && dk_w && (fz_w || fo_d)) $fatal(1, "decode: two kinds of pieces at once");
`endif

  // ------------------------------------------------------------ instruction register (D1 -> D2)
  logic        ir_v;
  logic        ir_at;          // ... since this cycle
  logic [7:0]  wb [16];          // (11 to 15: pieces of Build's loops)
  logic        ir_m, ir_d4, ir_sibp;
  logic [2:0]  ir_immc, ir_ipos;
  logic        pg, os32, as32, i_sv, i_lock;
  logic [2:0]  i_s;
  logic [1:0]  i_rep;
  logic [3:0]  ir_b0;          // its first byte's block (the opcode's, not a prefix's)
  logic [5:0]  ir_soff;        // first prefix / opcode byte relative to that block (signed)
  logic [4:0]  ir_iend;        // one past the last byte, relative to that block
  logic        ir_bad;         // not an instruction: a bad prediction (see a_bad)
  logic        ir_pt;
  logic        ir_fz, ir_fzp, ir_fz2;   // a fused pixel, first / second of a pair
  logic        ir_two;         // the rider can't go with the instruction: that one first, alone
  logic        ir_h2;          // now the rider
  logic [4:0]  ir_ie1;         // end of the first instruction
  logic [7:0]  ir_np;          // hints of the first instruction's block, its offset
  logic [2:0]  ir_off;
  logic        ir_rid;         // a rider behind the instruction (tetrium_pair.svh), at byte ir_rk
  logic [2:0]  ir_rk;          // (less 1: 0..7)
  logic [47:0] rwb;
  always_comb
    for (int k = 0; k < 6; k++) begin
      logic [7:0] m [8];
      for (int i = 0; i < 8; i++) m[i] = wb[(1 + i + k <= 10) ? 1 + i + k : 10];    // (a rider ends within the 11 bytes)
      rwb[k*8 +: 8] = m[ir_rk];
    end
  logic        ir_fo;          // a piece of Doom's rolled loops
  logic        ir_dk;          // a piece of Build's loops ...
  logic [5:0]  ir_dki;         // ... which
  wire [7:0] w0 = wb[0], w1 = wb[1], w2 = wb[2];

  // ------------------------------------------------------------ D2: fields of the instruction in IR
  wire [1:0] mod  = w1[7:6];
  wire [2:0] rm   = w1[2:0];
  wire       mod3 = (mod == 2'd3);
  // (computed from the bytes; only the registered copies are used downstream)
  // (modrm / immediate class / SIB / displacement size from the stored predecode)
  wire        has_modrm = ir_m;
  wire [2:0]  immc      = ir_immc;
  logic       imm_sext, imm_rel;
  always_comb begin
    imm_sext  = 1'b0; imm_rel = 1'b0;
    if (!pg)
      casez (w0)
        8'h6A, 8'h6B, 8'h83, 8'hEB, 8'b0111_????, 8'b1110_00??: imm_sext = 1'b1;
        8'hE8, 8'hE9: imm_rel = 1'b1;
        default: ;
      endcase
    else imm_rel = (w0[7:4] == 4'h8);
  end
  wire        sibp   = ir_sibp;
  // The displacement field starts behind the modrm / SIB byte; without a modrm byte it is a far
  // pointer's offset or a moffs (byte 1) or ENTER's level (byte 3).  The immediate starts at
  // ir_ipos (a far pointer's selector: behind its offset; ENTER's frame size: byte 1).
  wire [1:0] dpos = ir_m ? {1'b1, ir_sibp} : (immc == 3'd6) ? 2'd3 : 2'd1;
  wire [2:0] ipos = ir_ipos;
  // a piece of Build's loops: its fields and what A does (dk_t)
  dk_t         k_dk, dk_q;
  logic [31:0] k_disp, k_imm;
  logic [2:0]  k_base;
  logic        k_nb;             // (no base register)
  logic [7:0]  k_op, k_mrm;
  assign       c_dk = dk_q;
  wire [127:0] wbf = {wb[15], wb[14], wb[13], wb[12], wb[11], wb[10], wb[9], wb[8], wb[7], wb[6], wb[5], wb[4], wb[3], wb[2], wb[1], wb[0]};
  logic        k_ds, k_is;
  always_comb begin
    logic [4:0]  nx, ny;           // counts
    logic        xsh, xa, ya;      // X: a right shift; X, Y: with the mask
    logic [31:0] mi;               // the mask
    k_dk = '0; k_dk.w.v = 1'b1;
    k_base = 3'd0; k_nb = 1'b0;
    k_op = 8'h08; k_mrm = 8'h80;   // (bit 0: 32 bits; reg: the register loaded, stored or changed in E)
    nx = '0; ny = wb[2][4:0]; xsh = 1'b0; xa = 1'b0; ya = 1'b0;
    case (ir_dki)
      DK_H1, DK_H4:        mi = wbf[6*8 +: 32];
      DK_H5L:              mi = wbf[12*8 +: 32];
      DK_S1:               mi = wbf[10*8 +: 32];
      DK_D2, DK_D4:        mi = wbf[4*8 +: 32];
      default:             mi = wbf[7*8 +: 32];          // V1 V5 H6
    endcase
    case (ir_dki)
      DK_V1: begin k_dk.c1 = 1'b1; k_dk.w.s3 = 1'b1; k_dk.xv = 1'b1; k_dk.xs = 3'd1; nx = wb[2][4:0]; xsh = 1'b1;
                   k_dk.yv = 1'b1; k_dk.ys = 3'd6; ya = 1'b1; k_dk.fk = DF_LY; end
      DK_V2: begin k_dk.w.d2 = 1'b1; k_dk.w.s6 = 1'b1; k_dk.av = 1'b1; k_dk.ar = 3'd2; k_dk.bv = 1'b1; k_dk.br = 3'd6; k_dk.bc = 1'b1; k_dk.fk = DF_B; end
      DK_V3: begin k_dk.w.c0 = 1'b1; k_base = 3'd3; k_mrm[5:3] = 3'd3; k_dk.xv = 1'b1; k_dk.xs = 3'd5; nx = wb[10][4:0]; xsh = 1'b1; k_dk.fk = DF_SX; end
      DK_V5: begin k_dk.w.s3 = 1'b1; k_dk.w.d2 = 1'b1; k_op[0] = 1'b1; k_mrm = 8'hC8; k_dk.yv = 1'b1; k_dk.ys = 3'd5; ya = 1'b1;
                   k_dk.av = 1'b1; k_dk.ar = 3'd2; k_dk.a8 = 1'b1; k_dk.fk = DF_A; end
      DK_V6: begin k_dk.w.d2 = 1'b1; k_dk.av = 1'b1; k_dk.ar = 3'd2; k_dk.a8h = 1'b1; k_dk.ac = 1'b1; k_dk.fk = DF_A; end
      DK_V7: begin k_dk.w.s5 = 1'b1; k_base = 3'd3; k_mrm[5:3] = 3'd3; k_dk.av = 1'b1; k_dk.ar = 3'd5; k_dk.ac = 1'b1; k_dk.fk = DF_A; end
      DK_V8L: begin k_dk.w.d7 = 1'b1; k_op[0] = 1'b1; k_base = 3'd7; k_mrm[5:3] = 3'd1; k_dk.av = 1'b1; k_dk.ar = 3'd7; k_dk.fk = DF_A; end
      DK_H1: begin k_dk.w.c0 = 1'b1; k_op[0] = 1'b1; k_base = 3'd7; k_mrm[5:3] = 3'd3; k_dk.xv = 1'b1; nx = -wb[4][4:0]; xa = 1'b1; k_dk.fk = DF_LX; end
      DK_H2: begin k_dk.w.s6 = 1'b1; k_dk.w.d2 = 1'b1; k_dk.bd = 1'b1; k_dk.av = 1'b1; k_dk.ar = 3'd6;  k_dk.sub = 1'b1; k_dk.bv = 1'b1; k_dk.br = 3'd2; k_dk.bc = 1'b1; k_dk.fk = DF_B; end
      DK_H3: begin k_dk.w.d7 = 1'b1; k_mrm[5:3] = 3'd1; k_dk.av = 1'b1; k_dk.ar = 3'd7; k_dk.sub = 1'b1; k_dk.fk = DF_A; end
      DK_H4: begin k_dk.w.c0 = 1'b1; k_dk.xv = 1'b1; k_dk.xs = 3'd2; nx = -wb[4][4:0]; xa = 1'b1; k_dk.fk = DF_LX; end
      DK_H5, DK_H5L: begin k_dk.w.c0 = 1'b1; k_mrm[5:3] = 3'd1; k_dk.xv = 1'b1; k_dk.xs = 3'd2; nx = -wb[10][4:0]; xa = (ir_dki == DK_H5L); k_dk.fk = xa ? DF_LX : DF_RX; end
      DK_H6: begin k_dk.w.c0 = 1'b1; k_base = 3'd1; k_mrm[5:3] = 3'd3; k_dk.xv = 1'b1; xa = 1'b1; k_dk.fk = DF_LX; end
      DK_H7: begin k_dk.w.s6 = 1'b1; k_dk.w.d2 = 1'b1; k_dk.bd = 1'b1; k_op[0] = 1'b1; k_mrm = 8'hD8; k_dk.av = 1'b1; k_dk.ar = 3'd6;  k_dk.sub = 1'b1; k_dk.bv = 1'b1;
                   k_dk.br = 3'd2; k_dk.bc = 1'b1; k_dk.fk = DF_B; end
      DK_H8: begin k_dk.w.c0 = 1'b1; k_dk.w.s5 = 1'b1; k_mrm[5:3] = 3'd1; k_dk.xv = 1'b1; k_dk.xs = 3'd2; k_dk.av = 1'b1; k_dk.ar = 3'd5; k_dk.sub = 1'b1; k_dk.fk = DF_A; end
      DK_M1: begin k_dk.w.c0 = 1'b1; k_dk.w.s3 = 1'b1; k_dk.xv = 1'b1; k_dk.xs = 3'd5; nx = wb[6][4:0]; xsh = 1'b1; k_dk.yv = 1'b1; k_dk.ys = 3'd6; ny = wb[9][4:0]; k_dk.ysh = 1'b1; k_dk.fk = DF_SY; end
      DK_M2: begin k_dk.w.s5 = 1'b1; k_dk.w.d6 = 1'b1; k_dk.bd = 1'b1; k_dk.av = 1'b1; k_dk.ar = 3'd5; k_dk.bv = 1'b1; k_dk.br = 3'd6; k_dk.fk = DF_B; end
      DK_M3, DK_M3B: begin k_op = 8'h28; k_mrm = {5'b11_010, 1'b0, {2{ir_dki == DK_M3B}}}; k_dk.fk = DF_E; end
      DK_M4: begin k_dk.w.c0 = 1'b1; k_op[0] = 1'b1; k_mrm = 8'hD8; k_dk.xv = 1'b1; k_dk.xs = 3'd2; nx = wb[4][4:0]; xsh = 1'b1; k_dk.fk = DF_E; end
      DK_M6: begin k_dk.w.c0 = 1'b1; k_mrm[5:3] = 3'd7; k_dk.xv = 1'b1; k_dk.xs = 3'd1; nx = wb[10][4:0]; xsh = 1'b1; k_dk.fk = DF_SX; end
      DK_M7: begin k_dk.c1 = 1'b1; k_dk.ca = 1'b1; k_dk.av = 1'b1; k_dk.ar = 3'd1; k_dk.fk = DF_A; end
      DK_M8: begin k_dk.w.c0 = 1'b1; k_dk.w.d7 = 1'b1; k_op = 8'h18; k_mrm = 8'hD0; k_dk.xv = 1'b1; k_dk.xz = 1'b1; k_dk.av = 1'b1; k_dk.ar = 3'd7; k_dk.fk = DF_A; end
      DK_S1: begin k_dk.w.s3 = 1'b1; k_dk.w.c2 = 1'b1; k_dk.w.d6 = 1'b1; k_dk.xv = 1'b1; k_dk.xs = 3'd2; nx = wb[7][4:0]; xsh = 1'b1; k_dk.yv = 1'b1; k_dk.ys = 3'd3; k_dk.ysh = 1'b1; ya = 1'b1;
                   k_dk.av = 1'b1; k_dk.ar = 3'd6; k_dk.ak = 2'd2; k_dk.fk = DF_LY; end
      DK_S2: begin k_dk.w.d7 = 1'b1; k_dk.w.s5 = 1'b1; k_dk.av = 1'b1; k_dk.ar = 3'd7; k_dk.ak = 2'd3; k_dk.bv = 1'b1; k_dk.br = 3'd5; k_dk.fk = DF_B; end
      DK_S3: begin k_dk.w4 = 1'b1; k_op[0] = 1'b1; k_base = 3'd4; k_mrm[5:3] = 3'd3; k_dk.av = 1'b1; k_dk.ar = 3'd4; k_dk.sub = 1'b1; k_dk.fk = DF_A; end
      DK_S4: begin k_dk.w.s3 = 1'b1; k_dk.w.d2 = 1'b1; k_base = 3'd5; k_dk.av = 1'b1; k_dk.ar = 3'd7;  k_dk.yv = 1'b1; k_dk.ys = 3'd6; end
      // Quake: EDX + EBX (depth) or EDX + EBP (lighting) in A
      DK_D1: begin k_dk.w.c0 = 1'b1; k_dk.w.d2 = 1'b1; k_dk.w.s6 = 1'b1; k_dk.xv = 1'b1; k_dk.xs = 3'd2; nx = wb[6][4:0]; xsh = 1'b1; k_dk.av = 1'b1; k_dk.ar = 3'd3; k_dk.ak = 2'd1; k_dk.fk = DF_SX; end
      DK_D2: begin k_dk.w.c0 = 1'b1; k_dk.w.d2 = 1'b1; k_dk.w.d5 = 1'b1; k_dk.w.s6 = 1'b1; k_dk.xv = 1'b1; k_dk.xo = 1'b1; k_dk.yv = 1'b1; k_dk.ys = 3'd6; ya = 1'b1;
                   k_dk.av = 1'b1; k_dk.ar = 3'd3; k_dk.ak = 2'd1; k_dk.fk = DF_LX; end
      DK_D3: begin k_dk.w.s5 = 1'b1; k_dk.w.d2 = 1'b1; k_dk.w.d6 = 1'b1; k_op[0] = 1'b1; k_base = 3'd7; k_mrm[5:3] = 3'd0; k_dk.yv = 1'b1; k_dk.ys = 3'd5; ny = wb[6][4:0]; k_dk.ysh = 1'b1;
                   k_dk.av = 1'b1; k_dk.ar = 3'd3; k_dk.ak = 2'd1; k_dk.fk = DF_SY; end
      DK_D4: begin k_dk.w.c5 = 1'b1; k_dk.w.d2 = 1'b1; k_dk.w.s6 = 1'b1; k_dk.xv = 1'b1; k_dk.xs = 3'd5; k_dk.xo = 1'b1; k_dk.yv = 1'b1; k_dk.ys = 3'd6; ya = 1'b1;
                   k_dk.av = 1'b1; k_dk.ar = 3'd3; k_dk.ak = 2'd1; k_dk.fk = DF_LX; end
      DK_D5: begin k_dk.w.d7 = 1'b1; k_op[0] = 1'b1; k_base = 3'd7; k_mrm[5:3] = 3'd5; k_dk.av = 1'b1; k_dk.ar = 3'd7; k_dk.fk = DF_A; end
      DK_L1, DK_L6: begin k_dk.w.hb = 1'b1; k_dk.w.d2 = 1'b1; k_base = 3'd6; k_mrm[5:3] = 3'd1; k_dk.av = 1'b1; k_dk.ar = 3'd5; k_dk.ak = 2'd1; k_dk.fk = DF_A; end
      DK_L2: begin k_dk.w.hc = 1'b1; k_dk.w.d2 = 1'b1; k_base = 3'd3; k_mrm[5:3] = 3'd4; k_dk.av = 1'b1; k_dk.ar = 3'd5; k_dk.ak = 2'd1; k_dk.fk = DF_A; end
      DK_L3: begin k_dk.w.hb = 1'b1; k_dk.w.hc = 1'b1; k_dk.w.hn = 1'b1; k_dk.w.d2 = 1'b1; k_op[0] = 1'b1; k_base = 3'd7; k_mrm[5:3] = 3'd0; k_dk.av = 1'b1; k_dk.ar = 3'd5; k_dk.ak = 2'd1; k_dk.fk = DF_A; end
      DK_L4: begin k_dk.w.d2 = 1'b1; k_base = 3'd3; k_mrm[5:3] = 3'd4; k_dk.av = 1'b1; k_dk.ar = 3'd5; k_dk.ak = 2'd1; k_dk.fk = DF_A; end
      DK_L7: begin k_dk.w.hc = 1'b1; k_base = 3'd3; k_mrm[5:3] = 3'd4; end
      DK_W1: begin k_nb = 1'b1; k_op[0] = 1'b1; k_mrm = 8'h91; k_dk.fk = DF_E; end
      default: ;
    endcase
    // (A adds the immediate, B the displacement; those at 2 and 3 / 2, 4, 5, 7 and 8 come by dpos / ipos)
    case (ir_dki)
      DK_H3:               k_disp = wbf[5*8 +: 32];
      DK_H7:               k_disp = wbf[11*8 +: 32];
      DK_L2:               k_disp = wbf[6*8 +: 32];
      DK_L4, DK_L7, DK_S2: k_disp = wbf[4*8 +: 32];
      default:             k_disp = wbf[8*8 +: 32];              // V2 H2 M2 M7
    endcase
    k_ds   = ir_dk && (ir_dki == DK_H3 || ir_dki == DK_H7 || ir_dki == DK_L2 || ir_dki == DK_L4 || ir_dki == DK_L7 || ir_dki == DK_S2 || ir_dki == DK_V2 ||
                       ir_dki == DK_H2 || ir_dki == DK_M2 || ir_dki == DK_M7);
    case (ir_dki)
      DK_H3:   k_imm = {{24{wb[2][7]}}, wb[2]};
      DK_H8:   k_imm = {{24{wb[10][7]}}, wb[10]};
      DK_D5:   k_imm = {{24{wb[5][7]}}, wb[5]};
      DK_S3:   k_imm = 32'd4;
      DK_S4:   k_imm = 32'd0;
      default: k_imm = {24'd0, wb[13]};                          // V5
    endcase
    k_is   = ir_dk && (ir_dki == DK_H3 || ir_dki == DK_H8 || ir_dki == DK_S3 || ir_dki == DK_S4 || ir_dki == DK_V5 || ir_dki == DK_D5);
    k_dk.xr = nx; k_dk.yr = ny[3:0];
    k_dk.xm = xsh ? 32'hFFFF_FFFF >> nx : (mi | {32{!xa}}) & {32{ir_dki != DK_M8}};      // (M8: XOR EAX,EAX)
    k_dk.ym = mi | {32{!ya}};
    // (in A only what is written counts: the rest as it comes)
    if (!ir_dk) begin k_dk.w = '0; k_dk.c1 = 1'b0; k_dk.w4 = 1'b0; k_dk.av = 1'b0; k_dk.bv = 1'b0; k_dk.xv = 1'b0; k_dk.yv = 1'b0; k_dk.ac = 1'b0; k_dk.a8 = 1'b0; k_dk.a8h = 1'b0; end
  end
  // dk_s: behind these the next piece follows (V2, H3, M2, S2 in D2 alone)
  wire        k_81   = (w0 == 8'h81) && (wb[6] == 8'h81);
  // (Quake: D1 alone; the first two texels of a row, whose EDX still comes from E; the last two)
  // (in its first cycle in IR: D1 may be one further when it stays longer)
  wire  [7:0] dk_at  = {ir_at && ({w0, w1, w2, wb[3]} == 32'h19C9_8847 || {w0, w1, w2, wb[3]} == 32'h19C9_01EB), ir_at && ({w0, w1, w2} == 24'h8A5E_01), ir_at && ({w0, w1, w2, wb[3]} == 32'h88F7_8A5E), ir_at && ({w0, w1, w2, wb[3]} == 32'h89D0_01DA),
                        ir_at && ({w0, w1, w2, wb[3]} == 32'h03F8_81C5), ir_at && k_81 && w1 == 8'hC5 && wb[7] == 8'hC6,
                        ir_at && ({w0, w1, wb[3]} == 24'h83EF_8A), ir_at && k_81 && w1 == 8'hC2 && wb[7] == 8'hD6};
  // (both outcomes formed first; dk_hit, the latest, selects last)
  wire  [5:0] dk_s1 = dk_nx(dk_s);
  wire  [5:0] dk_s0 = dk_at[0] ? DS_V2 + 6'd1 : dk_at[1] ? DS_H3 + 6'd1 : dk_at[2] ? DS_M2 + 6'd1 : dk_at[3] ? DS_S2 + 6'd1 :
                      dk_at[4] ? DS_D1 + 6'd1 : dk_at[5] ? DS_L1 : dk_at[6] ? DS_L6 : dk_at[7] ? DS_W1 : dk_s;
  wire  [3:0] dk_l1 = dk_lm(dk_s1), dk_l0 = dk_lm(dk_s0);
  wire        dk_go = dk_hit && d_go;
  wire        pc_go = fo_hit && d_go;
  logic       pc_miss;                           // a piece in D2 was none
  logic [5:0] pc_tm;
  // Doom's: the piece in D2 in plain instructions, the next one
  wire [31:0] k_4    = {w0, w1, w2, wb[3]};
  wire        k_s3   = ({w0, w1, wb[6]} == 24'h81C581) && (wb[7] == 8'hE1 || wb[7] == 8'hE2);
  wire        k_s1   = (k_4 == 32'h0FA4_E916), k_s1f = (k_4 == 32'h8A33_0FA4) && (wb[4] == 8'hE9) && (wb[5] == 8'h16);
  wire  [6:0] fk_at  = {ir_at && (k_4 == 32'h6689_170F), ir_at && k_s3 && !wb[7][1], ir_at && (k_s1 || k_s1f),
                        ir_at && k_s3 && wb[7][1], ir_at && (k_4 == 32'h8BD5_81C5), ir_at && (k_4 == 32'h8BCD_81C5), ir_at && (k_4 == 32'h8A04_0E81)};
  wire  [6:0] fk1    = {fk[FK_S], fk[FK_3], fk[FK_1], fk[FK_4], fk[FK_B], fk[FK_A], fk[FK_2]};
  wire  [6:0] fk0    = |fk_at ? fk_at : fk;
  wire        fk_f0  = (ir_at && k_s1f) || (fk_f && !(ir_at && k_s1));
  wire        fo_n   = |fk_at || (fo_on && !(|dk_at));
  wire  [3:0] dk_ng  = fo_on ? fk_ln1(fk1) : dk_l1;
  wire  [4:0] dk_lg  = fo_on ? fk_len(fk1) : dk_len(dk_s1);
  wire  [3:0] dk_nw  = fo_n ? fk_ln1(fk0) : dk_l0;
  wire  [4:0] dk_lw  = fo_n ? fk_len(fk0) : dk_len(dk_s0);
  always_ff @(posedge clk) begin
    dk_s  <= dk_go ? dk_s1 : dk_s0;
    if (rst)  dk_run <= 2'd0;
    else if (dk_go || |dk_at)        dk_run <= 2'd3;
    else if (cap && dk_run != 2'd0)  dk_run <= dk_run - 2'd1;
    dk_n1 <= pc_go ? dk_ng : dk_nw;
    dk_ln <= pc_go ? dk_lg : dk_lw;
    fk    <= (fo_hd && d_go) ? fk1 : fk0;
    fk_p  <= (fo_hd && d_go) ? fk_pat(fk1, fk_f) : fk_pat(fk0, fk_f0);
    fk_f  <= fk_f0;
    fo_on <= fo_n && !rst;
    pc_miss <= ir_issue && !kill_a && ir_bad && (ir_fo || ir_dk);
    if (rst || pc_miss) begin pc_tm <= 6'h3F; pc_ok <= 1'b0; end
    else begin
      if (pc_tm != 6'd0) pc_tm <= pc_tm - 6'd1;
      if (pc_tm == 6'd0 && (|fk_at || |dk_at)) pc_ok <= 1'b1;
    end
    dk_c  <= dk_go ? {dk_cls(dk_s1), dk_md(dk_s1)} : {dk_cls(dk_s0), dk_md(dk_s0)};
    // (after a reset W1, whose first two bytes are rare elsewhere)
    if (rst) begin dk_s <= DS_W1; dk_n1 <= dk_lm(DS_W1); dk_ln <= dk_len(DS_W1); dk_c <= {dk_cls(DS_W1), dk_md(DS_W1)}; end
  end
  logic [31:0] dw, iw;       // 4 bytes at the displacement / immediate position
  always_comb begin
    for (int k = 0; k < 4; k++) begin
      dw[k*8 +: 8] = (dpos == 2'd1) ? wb[1 + k] : (dpos == 2'd2) ? wb[2 + k] : wb[3 + k];
      case (ipos)                  // (written out: no adder in front of the multiplexer; 0: 8)
        3'd1:    iw[k*8 +: 8] = wb[1 + k];
        3'd2:    iw[k*8 +: 8] = wb[2 + k];
        3'd3:    iw[k*8 +: 8] = wb[3 + k];
        3'd4:    iw[k*8 +: 8] = wb[4 + k];
        3'd5:    iw[k*8 +: 8] = wb[5 + k];
        3'd6:    iw[k*8 +: 8] = wb[6 + k];
        3'd7:    iw[k*8 +: 8] = wb[7 + k];
        default: iw[k*8 +: 8] = wb[8 + k];
      endcase
    end
  end
  logic [31:0] disp, imm;
  // the immediate register: data input only (a sign-extension set / zero reset
  // inferred on the late immediate-select path costs the S/R pin setup)
  (* extract_reset = "no" *) logic [31:0] c_imm;
  assign c_imm_o = c_imm;
  // displacement field: size 4 / 2 bytes, 1 (sign-extended disp8, or ENTER's level), 0
  logic dz4, dz2, dzs, dz1;
  always_comb begin
    dz4 = ir_m ? ir_d4 : (immc == 3'd4) ? os32 : (immc == 3'd5) ? as32 : 1'b0;
    dz2 = dz4 || (ir_m ? (!as32 && mod != 2'd1 && ir_ipos == 3'd4) : (immc == 3'd4 || immc == 3'd5));
    dzs = ir_m && (mod == 2'd1);
    dz1 = dz2 || dzs || (!ir_m && immc == 3'd6);
    disp[7:0]   = dw[7:0] & {8{dz1}};
    disp[15:8]  = dz2 ? dw[15:8]  : {8{dzs && dw[7]}};
    disp[31:16] = dz4 ? dw[31:16] : {16{dzs && as32 && dw[7]}};
    if (k_ds) disp = k_disp;
  end
  // immediate field: immediate, far pointer selector, ENTER frame size
  logic iz4, iz2, iss, iz1;
  always_comb begin
    iz4 = os32 && ((immc == 3'd3) || (immc == 3'd7 && w0[0]));
    iz2 = (immc == 3'd2) || (immc == 3'd3) || (immc == 3'd4) || (immc == 3'd6) || (immc == 3'd7 && w0[0]);
    iz1 = iz2 || (immc == 3'd1) || (immc == 3'd7);
    iss = (immc == 3'd1) ? (imm_sext && iw[7]) : (immc == 3'd3) && imm_rel && iw[15];
    imm[7:0]   = iw[7:0] & {8{iz1}};
    imm[15:8]  = iz2 ? iw[15:8]  : {8{iss}};
    imm[31:16] = iz4 ? iw[31:16] : {16{iss}};
    if (k_is) imm = k_imm;
  end
  // EA base / index / scale / default segment (register numbers; a_sel decodes them last)
  logic [3:0] eab;                             // {valid, number}
  logic [4:0] eai;                             // {AL (XLAT), valid, number}
  logic [1:0] eas;
  logic       dss;
  always_comb begin
    logic ea, b5;
    ea  = has_modrm && !mod3;
    eas = (ea && sibp) ? w2[7:6] : 2'd0;
    b5  = sibp ? (w2[2:0] == 3'd5) : (rm == 3'd5);              // base 5: none with mod 0
    if (!has_modrm)          begin eab = {w0[6], 3'd3}; eai = {w0[6], 4'd0}; end   // XLAT (D7); none for a moffs (A0-A3)
    else if (mod3)           begin eab = {1'b1, rm};   eai = 5'd0; end   // the r/m register (selector of a DSCR uop)
    else if (!as32) begin
      eab = {!(rm == 3'd4 || rm == 3'd5 || (rm == 3'd6 && mod == 2'd0)), (rm == 3'd2 || rm == 3'd3 || rm == 3'd6) ? 3'd5 : 3'd3};
      eai = {1'b0, !(rm == 3'd6 || rm == 3'd7), 2'b11, rm[0]};
    end else begin
      eab = {!(b5 && mod == 2'd0), sibp ? w2[2:0] : rm};
      eai = {1'b0, sibp && (w2[5:3] != 3'd4), w2[5:3]};
    end
    dss = ea && (!as32 ? (rm == 3'd2 || rm == 3'd3 || (rm == 3'd6 && mod != 2'd0))
                       : ((sibp && w2[2:0] == 3'd4) || (b5 && mod != 2'd0)));
    if (ir_dk) begin eab = {!k_nb, k_base}; eai = 5'd0; eas = 2'd0; dss = (k_base[2:1] == 2'b10); end      // (SS: ESP, EBP)
  end
  // invalid forms that the microcode dispatch does not see
  logic lock_ok, ud;
  always_comb begin
    logic [2:0] rg;
    rg = w1[5:3];
    // LOCK: only on the memory-destination forms of these
    lock_ok = 1'b0;
    if (has_modrm && !mod3) begin
      if (!pg)
        casez (w0)
          8'b00??_?00?: lock_ok = (w0[5:3] != 3'd7);                     // ADD OR ADC SBB AND SUB XOR r/m,r
          8'h80, 8'h81, 8'h82, 8'h83: lock_ok = (rg != 3'd7);
          8'h86, 8'h87: lock_ok = 1'b1;                                  // XCHG
          8'hF6, 8'hF7: lock_ok = (rg == 3'd2) || (rg == 3'd3);          // NOT NEG
          8'hFE, 8'hFF: lock_ok = (rg == 3'd0) || (rg == 3'd1);          // INC DEC
          default: ;
        endcase
      else
        case (w0)
          8'hAB, 8'hB3, 8'hBB, 8'hB0, 8'hB1, 8'hC0, 8'hC1: lock_ok = 1'b1;   // BTS BTR BTC CMPXCHG XADD
          8'hBA: lock_ok = (rg >= 3'd5);
          default: ;
        endcase
    end
    ud = i_lock && !lock_ok;
    // MOV to / from CR1, CR4-CR7
    if (pg && (w0 == 8'h20 || w0 == 8'h22) && !(rg == 3'd0 || rg == 3'd2 || rg == 3'd3)) ud = 1'b1;
    if (!pg)
      case (w0)
        8'h8C: ud = ud || (rg > 3'd5);
        8'h8E: ud = ud || (rg > 3'd5) || (rg == 3'd1);                   // no MOV CS
        8'h8F, 8'hC6, 8'hC7: ud = ud || (rg != 3'd0);
        default: ;
      endcase
  end
  logic [2:0] sreg;
  always_comb begin
    if (!pg) begin
      case (w0)
        8'h8C, 8'h8E: sreg = w1[5:3];
        8'hC4:        sreg = 3'd0;
        8'hC5:        sreg = 3'd3;
        default:      sreg = {1'b0, w0[4:3]};
      endcase
      // (x87 ESC: the memory operand's segment, kept as FDS)
      if (HAS_FPU && (w0[7:3] == 5'b11011)) sreg = i_sv ? i_s : dss ? 3'd2 : 3'd3;
    end else
      case (w0)
        8'hB2:        sreg = 3'd2;
        8'hA8, 8'hA9, 8'hB5: sreg = 3'd5;
        default:      sreg = 3'd4;                       // A0 A1 B4
      endcase
  end
  // dispatch: ROM address and first-uop A fields from the dispatch table (M10K), read at the
  // IR capture by {pm, page, opcode, mod3}; group opcodes by {1, 01, group, reg, mod3} in the
  // undefined 0F 40-7F range (a real 0F 40-7F reads 0F 3F: the same #UD entry)
  // (cs_d and pm change only through serializing instructions: a refetch follows)
  logic [DISP_W-1:0] dtab;
  // (I/O instructions at CPL > IOPL / in V86: the sequence with the bitmap check)
  wire [ROM_AW+AF_BITS:0] ioe = io_ent(w0);
  wire              iov   = iochk && !pg && ioe[ROM_AW+AF_BITS];
  wire [ROM_AW-1:0] didx  = iov ? ioe[ROM_AW+AF_BITS-1:AF_BITS] : dtab[DISP_W-1 -: ROM_AW];
  wire [AF_BITS-1:0] af1  = iov ? ioe[AF_BITS-1:0] : disp_af(dtab) | (AF_BITS'({ir_fz2, 4'b0000}) << AF_AMODE_L);   // (AM_FZ as a first uop: a bit the table does not have)
  wire ir_issue;
`ifdef SIM
  // reference: the opcode-class / group / protected-mode tables
  wire        grp  = pg ? (w0 == 8'h00 || w0 == 8'h01 || w0 == 8'hBA) : (w0[7:4] == 4'hF && w0[2:1] == 2'b11);
  wire [2:0]  gsel = pg ? ((w0 == 8'h00) ? 3'd4 : (w0 == 8'h01) ? 3'd5 : 3'd6) : {1'b0, w0[3], w0[0]};
  // (x87: the page-1 opcode and mod3 bit the decoder dispatches an ESC at, see esc1)
  wire        esc  = HAS_FPU && !pg && (w0[7:3] == 5'b11011) && !fpnm;
  wire        pgx  = pg || esc;
  // (a real 0F 38 / 40-7F / E0-FF dispatches to 0F 3F)
  wire        ud4x = pg && (w0[7:6] == 2'b01 || w0[7:5] == 3'b111 || w0 == 8'h38);
  wire [7:0]  w0x  = esc ? (mod3 ? 8'h38 : {3'b111, w0[2:0], w1[5:4]}) : ud4x ? 8'h3F : w0;
  wire        m3x  = !esc ? mod3 : mod3 ? ((w0[2:0] == 3'd7) && (w1 == 8'hE0)) : w1[3];
  wire [10:0] didx0 = grp ? 11'(GROUP_BASE) | 11'({gsel, w1[5:3], mod3}) : {1'b0, pgx, w0x, m3x};
  wire [ROM_AW+AF_BITS:0] pme = grp ? pm_ent_g({gsel, w1[5:3], mod3}) : pm_ent_n({pgx, w0x, m3x});
  wire              pmv   = pm && pme[ROM_AW+AF_BITS];
  wire [ROM_AW-1:0] didx_r = iov ? ioe[ROM_AW+AF_BITS-1:AF_BITS] : pmv ? pme[ROM_AW+AF_BITS-1:AF_BITS] : ROM_AW'(didx0);
  wire [AF_BITS-1:0] af1r = grp ? grp_af({gsel, w1[5:3], mod3}) :
                            pgx ? class0f_af(opclass0f(w0x), m3x) : class_af(opclass(w0), mod3);
  wire [AF_BITS-1:0] af1_r = iov ? ioe[AF_BITS-1:0] : pmv ? pme[AF_BITS-1:0] : af1r;
  always_ff @(posedge clk)
    if (!rst && ir_issue && !ir_bad && !ir_fz && !ir_h2 && !kill_a && ((didx != didx_r && !(ud4x && didx == ROM_AW'({1'b0, 1'b1, 8'h3F, mod3}))) || af1 != af1_r))
      $fatal(1, "decode: dispatch table %h %h differs from the tables %h %h (op %h %h pg %0d pm %0d)",
             didx, af1, didx_r, af1_r, w0, w1, pg, pm);
`endif


  // ------------------------------------------------------------ block data by id
  // The IP and the predicted target of each block are kept by its id (fetch's 16-entry snapshot
  // ring: an id is not reused while its block is in the queue or IR) and read for IR in D2
  wire  [4:0]  ir_ie   = ir_two ? ir_ie1 : ir_iend;
  wire  [4:0]  ir_last = ir_ie - 5'd1;
  wire  [3:0]  ir_bid  = ir_b0 + {2'd0, ir_last[4:3]};       // block of the last byte
  logic [31:0] ir_bip, bpt_rd;
  tetrium_lutram #(.AW(4), .DW(32), .NR(1)) u_bip (.clk(clk), .clr(1'b0), .we(q_push),
      .waddr(q_bid), .wdata(q_ip), .raddr(ir_b0), .rdata(ir_bip));
  tetrium_lutram #(.AW(4), .DW(32), .NR(1)) u_bpt (.clk(clk), .clr(1'b0), .we(q_push),
      .waddr(q_bid), .wdata(q_ptgt), .raddr(ir_bid), .rdata(bpt_rd));
  wire  [31:0] st_ip = ir_bip + {{26{ir_soff[5]}}, ir_soff};
  wire  [31:0] nx_ip = ir_bip + {27'd0, ir_ie};

  // ------------------------------------------------------------ issue logic
  // Flags of every byte r (0..18, relative to the current block c = eoff[3]), from registers:
  // g_ok the bytes up to it are there and in sequence, with no predicted-taken end before it (the
  // third block: none up to it, no branch is that long); g_pt it is a predicted-taken end;
  // g_sk it is a prefix / escape that can be consumed with the instruction in front of it.
  // eoff selects one per length k = 1..11 (the instruction's last byte, the byte after it), the
  // length fields then select the instruction's.
  logic [11:1] k_ok, k_pt, k_sk;
  logic [21:0] gg_ok [2], gg_pt [2], gg_lt [2];     // lt: there, and not a predicted-taken end
  always_comb begin
    logic [18:0] g_ok [2], g_pt [2], g_sk [2];
    logic [8:1]  g_s1 [2];
    for (int c = 0; c < 2; c++) begin
      logic a1v, a2v;
      a1v = !qpt[c] && ((c == 0) ? (cnt >= 3'd2) : (cnt >= 3'd3));
      a2v = a1v && !qpt[c+1] && ((c == 0) ? (cnt >= 3'd3) : (cnt == 3'd4));
      for (int r = 0; r <= 18; r++) begin
        logic le, eq, lt, px;
        le = 3'(r) <= qe[c + r/8];
        eq = qpt[c + r/8] && (3'(r) == qe[c + r/8]);
        lt = !qpt[c + r/8] || (3'(r) < qe[c + r/8]);
        px = qpd[c + r/8][(r%8)*PDW] || qpd[c + r/8][(r%8)*PDW + 1];
        gg_lt[c][r] = (qpt[c + r/8] ? (3'(r) < qe[c + r/8]) : (r >= 16) || (3'(r) <= qe[c + r/8])) && ((r < 8) || ((r < 16) ? a1v : a2v));
        g_ok[c][r] = (r < 8) ? le : (r < 16) ? (a1v && le) : (a2v && lt);
        g_pt[c][r] = (r < 8) ? eq : (r < 16) ? (a1v && eq) : 1'b0;
        g_sk[c][r] = px && ((r < 8) ? (le && !eq) : (r < 16) ? (a1v && le && !eq) : (a2v && lt));
      end
    end
    for (int c = 0; c < 2; c++) begin gg_ok[c] = '0; gg_pt[c] = '0; gg_lt[c][21:19] = '0; gg_ok[c][18:0] = g_ok[c]; gg_pt[c][18:0] = g_pt[c]; end
    // g_s1: the same for an instruction of length 1, i.e. behind byte r - 1: not behind an escape (consumed
    // alone, the byte after it is the opcode)
    for (int c = 0; c < 2; c++)
      for (int r = 1; r <= 8; r++)
        g_s1[c][r] = g_sk[c][r] && !qpd[c][(r-1)*PDW + 1];
    // (shifted like the window bytes: {c, off[2]}, then off[1:0])
    begin
      logic [14:0] ao, ap, as;
      logic [3:0]  a1;
      for (int j = 0; j < 4; j++)
        case (eoff[3:2])
          2'd0:    a1[j] = g_s1[0][1 + j];
          2'd1:    a1[j] = g_s1[0][5 + j];
          2'd2:    a1[j] = g_s1[1][1 + j];
          default: a1[j] = g_s1[1][5 + j];
        endcase
      for (int j = 0; j < 15; j++) begin
        logic [4:0] j4;
        j4 = 5'(j) + 5'd4;
        case (eoff[3:2])
          2'd0:    begin ao[j] = g_ok[0][j]; ap[j] = g_pt[0][j]; as[j] = g_sk[0][j]; end
          2'd1:    begin ao[j] = g_ok[0][j4]; ap[j] = g_pt[0][j4]; as[j] = g_sk[0][j4]; end
          2'd2:    begin ao[j] = g_ok[1][j]; ap[j] = g_pt[1][j]; as[j] = g_sk[1][j]; end
          default: begin ao[j] = g_ok[1][j4]; ap[j] = g_pt[1][j4]; as[j] = g_sk[1][j4]; end
        endcase
      end
      for (int k = 1; k <= 11; k++) begin
        k_ok[k] = ao[4'(k - 1) + {2'd0, eoff[1:0]}];
        k_pt[k] = ap[4'(k - 1) + {2'd0, eoff[1:0]}];
        k_sk[k] = as[4'(k)     + {2'd0, eoff[1:0]}];
      end
      k_sk[1] = a1[eoff[1:0]];
    end
  end
  wire       l_ok, pt_end, l_sk;      // all its bytes are there, no bad prediction; it ends at a predicted-taken
                                      // branch; the byte after it goes with it
  wire [4:0] n_skb;                   // that byte
  logic [14:0] k_pc [5];
  always_comb
    for (int j = 0; j < 5; j++) begin
      logic [4:0] pc;
      k_pc[j] = '0;
      for (int k = 1; k <= 11; k++) begin pc = pcode(fw[k]); k_pc[j][k-1] = pc[j]; end
    end
  tetrium_lsel u_lok (.v({4'd0, k_ok}), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(l_ok));
  tetrium_lsel u_lpt (.v({4'd0, k_pt}), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(pt_end));
  tetrium_lsel u_lsk (.v({4'd0, k_sk}), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(l_sk));
  genvar gp;
  generate
  for (gp = 0; gp < 5; gp = gp + 1) begin : g_pc
    tetrium_lsel u_l (.v(k_pc[gp]), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(n_skb[gp]));
  end
  endgenerate
  // ------------------------------------------------------------ pairs (tetrium_pair.svh)
  // D1 only finds a rider by its form and length and takes both instructions; whether they can go
  // together (rp_ok) is known too late for the position and is registered: if not, D2 issues them one
  // after the other, the rider with a NOP in front of it (ir_two, ir_h2), and marks the first one in
  // the hint table of fetch, so that next time the second one is free to pair with the one behind it.
  // From registers: the class of the rider at each byte p of the queue, by length and what its second
  // byte has to be; then v_* per block c and byte r (relative to it) = the rider's first byte.
  localparam int RP = 24;
  logic [RP-1:0] x1, x2, x3, x5, x6, xj;  // length 1; 2 (register form); 3 (83); 5; 6 (81); Jcc: x2j, x6j
  logic [RP-1:0] x2j, x6j;
  always_comb begin
    logic [263:0] qa;
    qa = {8'h0, qd[3], qd[2], qd[1], qd[0]};
    for (int p = 0; p < RP; p++) begin
      logic [7:0] o, m;
      logic m3, mx;
      o = qa[p*8 +: 8]; m = qa[p*8 + 8 +: 8];
      m3 = (m[7:6] == 2'd3); mx = m3 && (m[5:4] != 2'b01);
      x1[p]  = (o[7:4] == 4'h4);
      x2j[p] = (o[7:4] == 4'h7);
      x2[p]  = m3 && ((o[7:6] == 2'b00 && o[5:4] != 2'b01 && !o[2] && o[0]) || o == 8'h85 || o == 8'h89 || o == 8'h8B);
      x3[p]  = mx && (o == 8'h83);
      x5[p]  = (o[7:6] == 2'b00 && o[5:4] != 2'b01 && o[2:0] == 3'd5) || (o == 8'hA9) || (o[7:3] == 5'b10111);
      x6[p]  = mx && (o == 8'h81);
      x6j[p] = qpd[p/8][(p%8)*PDW + 1] && (m[7:4] == 4'h8);
    end
    xj = x2j | x6j;
  end
  // (r = 1..15; the pair ends within the 11 bytes IR takes: v_g3: at most 3 bytes, behind 6 to 8)
  logic [10:1] kv_go, kv_pt, kv_n [5];
  always_comb begin
    logic [15:0] v_go [2], v_g3 [2], v_g2 [2], v_pt [2], v_n [2][5];
    logic [15:0] v_g1 [2];
    logic [15:0] sg, s3, sp, s1, sn [5];
    for (int c = 0; c < 2; c++)
      for (int r = 0; r < 16; r++) begin
        logic [4:0] n;
        logic [2:0] l;
        int p;
        p = c*8 + r;
        // (another instruction than a Jcc that ends at a predicted-taken end goes alone)
        v_g2[c][r] = (x1[p] && gg_lt[c][r]) || (x2[p] && gg_lt[c][r+1]) || (x2j[p] && gg_ok[c][r+1]);
        v_g3[c][r] = v_g2[c][r] || (x3[p] && gg_lt[c][r+2]);
        v_go[c][r] = v_g3[c][r] || (x5[p] && gg_lt[c][r+4]) || (x6[p] && gg_lt[c][r+5]) ||
                     (x6j[p] && gg_ok[c][r+5]);
        // (behind a one-byte instruction: that byte is no prefix or escape)
        v_g1[c][r] = v_go[c][r] && (p != 0) && !qpd[(p-1+32)/8 % 4][((p+7)%8)*PDW] && !qpd[(p-1+32)/8 % 4][((p+7)%8)*PDW + 1];
        v_pt[c][r] = (x2j[p] && gg_pt[c][r+1]) || (x6j[p] && gg_pt[c][r+5]);
        l = x1[p] ? 3'd1 : (x2[p] || x2j[p]) ? 3'd2 : x3[p] ? 3'd3 : x5[p] ? 3'd5 : 3'd6;
        n = 5'(r) + {2'd0, l};
        for (int j = 0; j < 5; j++) v_n[c][j][r] = n[j];
      end
    for (int j = 0; j < 16; j++) begin
      logic [4:0] j4;
      j4 = 5'(j) + {2'b00, eoff[2], 2'b00};
      sg[j] = !j4[4] && v_go[eoff[3]][j4[3:0]];
      s1[j] = !j4[4] && v_g1[eoff[3]][j4[3:0]];
      s3[j] = !j4[4] && v_g3[eoff[3]][j4[3:0]];
      sp[j] = !j4[4] && v_pt[eoff[3]][j4[3:0]];
      for (int b = 0; b < 5; b++) sn[b][j] = v_n[eoff[3]][b][j4[3:0]];
    end
    kv_go = '0; kv_pt = '0;
    for (int b = 0; b < 5; b++) kv_n[b] = '0;
    for (int k = 1; k <= 8; k++) begin
      logic [3:0] i;
      i = 4'(k) + {2'd0, eoff[1:0]};
      kv_go[k] = (k == 1) ? s1[i] : (k <= 5) ? sg[i] : s3[i];
      kv_pt[k] = sp[i];
      for (int b = 0; b < 5; b++) kv_n[b][k] = sn[b][i];
    end
  end
  // Per length k of the first instruction: the end of the pair or of the instruction alone, the next
  // position (with a skipped prefix) and the predicted end, selected once by the length
  wire         np1  = cb ? qnp[1][off] : qnp[0][off];     // hint: not a pair last time
  // (none in Build's loops: a pair could take the first instruction of the next piece)
  wire         r_en = prok && !np1 && (dk_run == 2'd0);
  logic [14:0] kx_go, kx_pt, kx_sk, kx_n [5], kx_e [5];
  always_comb begin
    kx_go = '0; kx_pt = '0; kx_sk = '0;
    for (int b = 0; b < 5; b++) begin kx_n[b] = '0; kx_e[b] = '0; end
    for (int k = 1; k <= 11; k++) begin
      logic       go;
      logic [4:0] n, e, m;
      go = r_en && (k <= 8) && kv_go[(k <= 8) ? k : 10];
      n  = {2'd0, off} + 5'(k);
      m  = {2'd0, off} + 5'(k + 1);
      kx_go[k-1] = go;
      kx_pt[k-1] = go ? kv_pt[(k <= 8) ? k : 10] : k_pt[k];
      kx_sk[k-1] = !go && k_sk[k];
      for (int b = 0; b < 5; b++) begin
        e[b] = go ? kv_n[b][(k <= 8) ? k : 10] : n[b];
        kx_e[b][k-1] = e[b];
        kx_n[b][k-1] = go ? kv_n[b][(k <= 8) ? k : 10] : k_sk[k] ? m[b] : n[b];
      end
    end
    // (longer than the window: never taken, but its end counts for the position checks)
    for (int k = 12; k <= 15; k++) begin
      logic [4:0] n;
      n = {2'd0, off} + 5'(k);
      for (int b = 0; b < 5; b++) begin kx_e[b][k-1] = n[b]; kx_n[b][k-1] = n[b]; end
    end
  end
  wire        rgo, cx_pt, cx_sk;                // (count only when the first instruction is taken: l_ok)
  wire  [4:0] cx_n, cx_e;
  wire [15:0] rp_om;                            // the rider's first two bytes
  tetrium_lsel u_rgo (.v(kx_go), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(rgo));
  tetrium_lsel u_cpt (.v(kx_pt), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(cx_pt));
  assign cx_sk = l_sk && !rgo;                  // (rgo last)
`ifdef SIM
  wire   cx_skr;
  tetrium_lsel u_csk (.v(kx_sk), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(cx_skr));
  always_ff @(posedge clk) if (!rst && hv && l_ok && cx_skr != cx_sk) $fatal(1, "decode: skipped prefix");
`endif
  generate
  for (gp = 0; gp < 5; gp = gp + 1) begin : g_rp
    tetrium_lsel u_n (.v(kx_n[gp]), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(cx_n[gp]));
    tetrium_lsel u_e (.v(kx_e[gp]), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(cx_e[gp]));
  end
  for (gp = 0; gp < 16; gp = gp + 1) begin : g_ro
    wire [8:0] fb;
    genvar gk;
    for (gk = 1; gk <= 9; gk = gk + 1) begin : g_k
      assign fb[gk-1] = fw[gk + gp/8][gp % 8];
    end
    tetrium_lsel u_o (.v({6'd0, fb}), .d4(lf.l4d), .i4(lf.l4i), .la(lf.la), .lb(lf.lb), .y(rp_om[gp]));
  end
  endgenerate
  wire        ld_ok, ld_f, ld_j;
  wire  [7:0] ld_w;
  assign {ld_ok, ld_f, ld_j, ld_w} = lead_dec(pg1, fw[0], fw[1]);
  wire        rp_ok = ld_ok && !pfx_lock && !pfx_rep[1] && eo_os && eo_as && rider_ok(rp_om[7:0], rp_om[15:8], ld_w, ld_f, ld_j);
  // a predicted-taken end inside the instruction (its bytes after it never come), or on a
  // prefix / escape byte (consumed on their own, so it can't be a branch).  Nothing is consumed,
  // the state stays: bad_q puts a marker into IR
  wire       bpfx   = cb_pt && (off == cb_e) && lf.praw;
  wire       bad    = hv && !fz_w && !fo_w && (cb_pt || (nbv && (nb_pt || (n2v && n2_pt)))) && (!l_ok || bpfx);
  logic      bad_q;
  wire [4:0] badpos = cb_pt ? {2'd0, cb_e} : nb_pt ? {2'd1, cb ? qe[2] : qe[1]} : {2'd2, cb ? qe[3] : qe[2]};

  // sequencer state from the uop currently in A
  // micro-loop (ENTER level): a uop with 'lp' continues at next + 1 (a uop without
  // A-stage fields) when the count register is zero, else the count is decremented
  logic [4:0] ucnt;
  wire        lpx  = a_uw[UW_LP_L] && (ucnt == 5'd0);
  wire [ROM_AW-1:0] uw_next = {a_uw[UW_NEXT_L+1 +: UW_NEXT_W-1], a_uw[UW_NEXT_L] | lpx};
  wire [AF_BITS-1:0] uw_na = lpx ? '0 : a_uw[AF_BITS-1:0];   // na_* fields are the low bits
  logic  a_bad_r;
  assign a_bad     = a_bad_r && !kill_a;
  assign a_vld_eff = a_valid && !kill_a;
  // (a REP whose count ran out ends the sequence early (a_repkill, late): the next uop is still
  // selected, without its valid bit, so the instruction behind it comes one cycle later)
  wire   seq_more  = a_valid && !a_af[AF_ISLAST_L] && !(a_af[AF_ENDNR_L] && !c_rep[1]);
  assign a_last    = !(seq_more && !a_repkill && !kill_a);

  // D2 issues IR to A1 when A does not hold.  D1 takes the next instruction whenever none waits behind
  // IR: into IR when that is free or issuing, else to wait there (sk).
  // (a flush empties the queue and IR whatever D1 does in its cycle)
  wire ir_go_nh = ir_v && !seq_more && !ir_two;   // IR issues and is free
  assign ir_issue = ir_v && !seq_more && !hold_a_l;
  wire ir_sp    = ir_issue && ir_two;             // ... issues the first of two
  // (the hint table; a wrong hint costs time only)
  // It also keeps riders off the first instruction of a fused pixel (01 CA 8A), of a piece of a loop, and
  // off the pairs dk_at looks for (and off what comes right behind one: dk_run is 3): such a pair goes once, its hint sends the first one alone from then on.
  wire rx_pc = (rwb[23:0] == 24'h8A_CA01) || (rwb[23:16] == 8'h81 && (rwb[15:0] == 16'hCD8B || rwb[15:0] == 16'hD58B || rwb[15:0] == 16'hF803)) ||
               (rwb[15:0] == 16'hEF83) || (rwb[15:0] == 16'hC581) || (rwb[15:0] == 16'hC281) ||
               (rwb[23:0] == 24'h01_D089) || (rwb[23:0] == 24'h81_DA01) || (rwb[23:0] == 24'h8A_EA01);
  always_ff @(posedge clk) begin
    np_we <= (ir_sp || (ir_rid && !ir_two && !ir_h2 && ((ir_issue && rx_pc) || (ir_at && (&dk_run))))) && !kill_a && !rst;
    np_a  <= ir_bip[12:3];
    np_d  <= ir_np | (8'd1 << ir_off);
  end
  // (fo_d, not fo_w: no piece of Build's loops starts with a prefix)
  wire pfx_b    = hv && l_pfx && !bpfx;
  wire use_pfx  = pfx_b && !fo_d;
`ifdef SIM
  always_ff @(posedge clk) if (!rst && hv && l_pfx && dk_w) $fatal(1, "decode: a prefix taken for a piece");
`endif
  wire capok_b  = hv && !l_pfx && !bpfx && l_ok && !fp_v;
  wire capok_i  = capok_b && !fz_w && !fo_w;
  wire capok    = capok_i || fo_hit;
  wire cap      = capok && d_go;
  assign ir_den = hold_a_l ? !ir_v : (!ir_v || ir_go_nh);   // IR may take a new instruction
  // ... or goes on to the second of two: the registers that change then take their new value through the
  // D1 side (ir_2n, early), with the enable of a machine without pairs: seq_more is late
  wire   ir_2n  = ir_v && ir_two;
  wire   ir_dx  = hold_a_l ? !ir_v : (!ir_v || !seq_more);
  // (registered: nothing could be consumed last cycle and nothing could change since:
  // no push, no queue / position movement of its own; the core's drain detection only)
  logic d_stq;
  always_ff @(posedge clk)
    d_stq <= !rst && !flush_front && !use_pfx && !q_push && !big;
  // (!capok of last cycle = !iss_q (= cap registered) whenever IR is empty now: with IR
  //  empty or issuing last cycle cap was capok; capok, the deepest D1 term, stays out)
  assign d_starve = d_stq && !iss_q && !bad_q && !ir_v && !fp_v && !a_valid && !a_bad;
`ifdef SIM
  always_ff @(posedge clk) if (!rst && 3'(dk_go) + 3'(fo_hd && d_go) + 3'(fz_hit) + 3'((capok_i && d_go) || use_pfx) > 3'd1) $fatal(1, "decode: two ways on for the position");

  always_ff @(posedge clk) if (!rst) begin
    if (n_eoff != (dk_go ? dk_ie : fz_w ? (fz_hit ? fz_end : n_eoff_p) : fo_w ? ((fo_hd && d_go) ? {2'd0, off} + fk_len(fk) : n_eoff_p) : ((capok_i && d_go) || use_pfx) ? n_eoff_c : n_eoff_p))
      $fatal(1, "decode: the position differs");
    if (fo_hit && d_go && (eos_p || eas_p || p0f_p)) $fatal(1, "decode: a prefix state with a piece");
    if (fz_hit && (eos_p || eas_p || p0f_p)) $fatal(1, "decode: a prefix state with a pixel");
    if (fz_t && (fz_hit || fo_hit)) $fatal(1, "decode: a piece after giving up");
  end
  int fz_cnt [4] /*verilator public*/;
  initial begin fz_cnt[0] = 0; fz_cnt[1] = 0; fz_cnt[2] = 0; fz_cnt[3] = 0; end
  always_ff @(posedge clk) if (!rst) begin
    if (inject && !(flush_front && kill_a)) $fatal(1, "decode: inject without a flush");
    if (flush_front != kill_a) $fatal(1, "decode: flush without a kill");
    // the flags against the direct form: length, end of the sequence, predicted ends
    if (hv && !fz_w && !fo_w) begin
      logic [4:0] lim; logic [4:0] lst; logic w_ok, w_pt, w_bad;
      lst = iend - 5'd1;
      lim = !((cb_pt) || (cb ? qe[1] : qe[0]) != 3'd7) && nbv ? (!nb_pt && n2v ? {2'd2, n2_pt ? (cb ? qe[3] : qe[2]) : 3'd7} : {2'd1, cb ? qe[2] : qe[1]}) : {2'd0, cb_e};
      w_pt  = (cb_pt && lst == {2'd0, cb_e}) || (!cb_pt && nbv && nb_pt && lst == lim);
      w_bad = (cb_pt && lst > lim) || (!cb_pt && nbv && nb_pt && lst > lim) || (!cb_pt && nbv && !nb_pt && n2v && n2_pt && lst >= lim);
      w_ok  = (lst <= lim) && !w_bad;
      if (l_ok != w_ok || pt_end != w_pt || (bad != (w_bad || bpfx)))
        $fatal(1, "decode: flags differ ok %b/%b pt %b/%b bad %b/%b (eoff %0d iend %0d cnt %0d)", l_ok, w_ok, pt_end, w_pt, bad, w_bad || bpfx, eoff, iend, cnt);
      if (lf.praw != (f0 == 8'h26 || f0 == 8'h2E || f0 == 8'h36 || f0 == 8'h3E || f0 == 8'h64 || f0 == 8'h65 ||
                      f0 == 8'h66 || f0 == 8'h67 || f0 == 8'hF0 || f0 == 8'hF2 || f0 == 8'hF3 || f0 == 8'h0F))
        $fatal(1, "decode: predecode prefix flag differs (%02x)", f0);
    end
    if (ir_issue && ir_fz && !kill_a) fz_cnt[0] <= fz_cnt[0] + 1;
    if (ir_issue && ir_fzp && !kill_a) fz_cnt[2] <= fz_cnt[2] + 1;
    if (ir_issue && ir_fz2 && fz_al && !kill_a && !hold_a && !seq_more) fz_cnt[3] <= fz_cnt[3] + 1;
    if (fz_done) fz_cnt[1] <= fz_cnt[1] + 1;
  end
`endif

  // ROM
  logic [ROM_AW-1:0] rom_addr;
  logic       rom_en;
  wire [ROM_AW+AF_BITS-1:0] ient = inj_ent(inject_id);
  wire [AF_BITS-1:0] inj_af = ient[AF_BITS-1:0];
  always_comb begin
    if (inject)        rom_addr = ient[ROM_AW+AF_BITS-1:AF_BITS];
    else if (seq_more) rom_addr = uw_next;
    else               rom_addr = didx;
  end
  assign rom_en = inject || !hold_a;
  tetrium_rom #(.AW(ROM_AW), .DW(UW_BITS), .FILE(`UCODE_FILE)) u_rom (
      .clk(clk), .re(rom_en), .addr(rom_addr), .q(a_uw));
`ifdef UCOV
  always_ff @(posedge clk) if (rom_en) a_upc <= rom_addr;
`endif

  // ------------------------------------------------------------ queue
`ifdef SIM
  always_ff @(posedge clk)
    if (!rst && (cnt > 3'd4 || (pop && cnt == 3'd0) || (pop2 && cnt == 3'd1) || (q_push && cnt == 3'd4 && !pop && !flush_front)))
      $fatal(1, "decode: block queue count %0d (push %0d pop %0d)", cnt, q_push, pop);
`endif
  wire [2:0] wpos = cnt - npop;
  always_ff @(posedge clk) begin
    if (rst || flush_front) cnt <= '0;
    else                    cnt <= cnt + {2'd0, q_push} - npop;
    if (wpos == 3'd0) hbid <= q_bid;
    else              hbid <= hbid + {1'b0, npop};
    for (int i = 0; i < 4; i++) begin
      if (wpos == 3'(i)) begin      // first free slot: written every cycle, counted only on push
        qd[i] <= q_data; qs[i] <= q_s; qe[i] <= q_e; qpt[i] <= q_pt; qpd[i] <= q_pd; qnp[i] <= q_np | {8{q_ip[31:12] == clp}};
      end else if (pop2) begin
        if (i < 2) begin
          qd[i] <= qd[i+2]; qs[i] <= qs[i+2]; qe[i] <= qe[i+2]; qpt[i] <= qpt[i+2]; qpd[i] <= qpd[i+2]; qnp[i] <= qnp[i+2];
        end
      end else if (pop && i < 3) begin
        qd[i] <= qd[i+1]; qs[i] <= qs[i+1]; qe[i] <= qe[i+1]; qpt[i] <= qpt[i+1]; qpd[i] <= qpd[i+1]; qnp[i] <= qnp[i+1];
      end
    end
  end

`ifdef SIM
  // the blocks' ids are consecutive
  logic [3:0] qbid_c [4];
  always_ff @(posedge clk) begin
    for (int i = 0; i < 4; i++)
      if (wpos == 3'(i)) qbid_c[i] <= q_bid; else if (pop2 && i < 2) qbid_c[i] <= qbid_c[i+2]; else if (pop && !pop2 && i < 3) qbid_c[i] <= qbid_c[i+1];
    if (!rst) for (int i = 0; i < 4; i++)
      if (3'(i) < cnt && qbid_c[i] != hbid + 4'(i)) $fatal(1, "decode: block ids are not consecutive");
  end
`endif
  // ------------------------------------------------------------ A-stage selects, encoded
  // tetrium_asel.svh's asel / aexsel with register and segment numbers in place of one-hot
  // vectors: the sources are selected first, one decoder at the end (asel1)
  typedef struct packed {
    logic dm; logic [1:0] sc; logic [2:0] areg; logic asub, aex;
    logic sv; logic [3:0] s;                       // segment select 0-8
    logic [AS_DW-1:0] d;
    logic il, iv; logic [2:0] i;                   // index: AL, register
    logic bv; logic [2:0] b;                       // base
  } ase_t;
  function automatic ase_t asele(input logic [AF_BITS-1:0] af, input logic [3:0] ea_b, input logic [4:0] ea_i,
                                 input logic [1:0] ea_s, input logic sovr_v, input logic [2:0] sovr, input logic dsv);
    ase_t r;
    logic [4:0] am;
    logic ea;
    am = af[AF_AMODE_L +: AF_AMODE_W];
    r = '0;
    ea = (am == AM_EA) || (am == AM_EA2) || (am == AM_EA3) || (am == AM_EAC);
    r.sc = ea ? ea_s : 2'd0;
    r.bv = (ea || am == AM_DSCR) ? ea_b[3] : (am == AM_POP || am == AM_POPN || am == AM_SI || am == AM_DI || am == AM_FZ || am == AM_FZB);
    r.b  = (am == AM_POP || am == AM_POPN) ? 3'd4 : (am == AM_SI || am == AM_FZB) ? 3'd6 : (am == AM_DI) ? 3'd7 : (am == AM_FZ) ? 3'd0 : ea_b[2:0];
    r.iv = ea && ea_i[3]; r.il = ea && ea_i[4]; r.i = ea_i[2:0];
    r.d[0]  = (am == AM_EA) || (am == AM_EAC);
    r.d[1]  = (am == AM_EA2); r.d[11] = (am == AM_EA3);
    r.d[2]  = (am == AM_VEC); r.d[3]  = (am == AM_VEC2);
    r.d[8]  = (am == AM_TA) || (am == AM_TAH) || (am == AM_DSCR) || (am == AM_DSCT) || (am == AM_TSS) || (am == AM_LIN) || (am == AM_TSSA);
    r.d[9]  = (am == AM_DSCI); r.d[10] = (am == AM_IDT);
    r.dm = (am == AM_DSCR) || (am == AM_DSCT);
    r.sv = (am != AM_NONE) && (am != AM_LIN);
    case (am)
      AM_TAS, AM_POP, AM_POPN:      r.s = 4'd2;
      AM_DI:                        r.s = 4'd0;
      AM_FZ, AM_FZB:                r.s = 4'd3;
      AM_DSCR, AM_DSCT, AM_DSCI:    r.s = 4'd6;
      AM_VEC, AM_VEC2, AM_IDT:      r.s = 4'd7;
      AM_TSS, AM_TSSA:              r.s = 4'd8;
      default:                      r.s = sovr_v ? {1'b0, sovr} : (dsv && am != AM_SI) ? 4'd2 : 4'd3;
    endcase
    return r;
  endfunction
  function automatic ase_t aexsele(input logic pgi, input logic [7:0] op, input logic [7:0] mrm, input logic [7:0] ib, input ase_t df);
    ase_t r;
    logic m3, x_mov, x_rm, x_add, x_imm, x_inc, x_ari, x_sub, x_d1, x_c1, x_lea, ax;
    logic [2:0] rg, rmv;
    m3 = (mrm[7:6] == 2'd3); rg = mrm[5:3]; rmv = mrm[2:0];
    x_mov = m3 && (op == 8'h8B || op == 8'h89);
    x_add = m3 && (op == 8'h01 || op == 8'h03);
    x_rm  = op[1];                                       // 8B / 03: the source is r/m, the destination reg
    x_imm = (op[7:3] == 5'b10111);
    x_inc = (op[7:4] == 4'h4);
    x_ari = m3 && (op == 8'h81 || op == 8'h83) && (rg == 3'd0 || rg == 3'd5);
    x_sub = x_ari && rg[0];
    x_d1  = m3 && (op == 8'hD1) && (rg == 3'd4);
    x_c1  = m3 && (op == 8'hC1) && (rg == 3'd4) && ib[4:2] == 3'd0 && ib[1:0] != 2'd0;
    x_lea = !m3 && (op == 8'h8D);
    ax = !pgi && (x_mov || x_add || x_imm || x_inc || x_ari || x_d1 || x_c1);
    r = df;
    r.aex  = ax || (x_lea && !pgi);
    r.asub = x_sub && !pgi;
    r.sv   = df.sv && !r.aex;
    if (ax) begin
      r.dm = 1'b0; r.il = 1'b0;
      r.sc = x_c1 ? ib[1:0] : 2'd0;
      r.bv = !(x_imm || x_c1);
      r.iv = x_add || x_d1 || x_c1;
      r.d  = '0;
      r.d[4] = x_imm || (x_ari && !rg[0]); r.d[5] = x_sub; r.d[6] = x_inc && !op[3]; r.d[7] = x_inc && op[3];
    end
    // (the numbers count only with their valid bits)
    if (!pgi && (op[7:4] == 4'h4))                                       r.b = op[2:0];
    else if (!pgi && m3 && (op == 8'h89 || op == 8'h03))                 r.b = rg;
    else if (!pgi && m3 && (op == 8'h8B || op == 8'h01 || x_ari || x_d1)) r.b = rmv;
    if (m3) r.i = (op == 8'h01) ? rg : rmv;             // (a register form has no EA index)
    r.areg = (op[7:3] == 5'b10111 || op[7:4] == 4'h4) ? op[2:0] : (op == 8'h8B || op == 8'h03 || op == 8'h8D) ? rg : rmv;
    return r;
  endfunction
  function automatic logic [ASEL_W-1:0] asel1(input ase_t e);
    logic [7:0] bb, ii;
    logic [AS_SW-1:0] ss;
    for (int k = 0; k < 8; k++) begin bb[k] = e.bv && (e.b == 3'(k)); ii[k] = e.iv && (e.i == 3'(k)); end
    for (int k = 0; k < AS_SW; k++) ss[k] = e.sv && (e.s == 4'(k));
    return {e.dm, e.sc, e.areg, e.asub, e.aex, ss, e.d, e.il, ii, bb};
  endfunction
`ifdef SIM
  // reference: the one-hot functions
  function automatic logic [7:0] oh8(input logic v, input logic [2:0] n); oh8 = v ? 8'(1) << n : 8'd0; endfunction
  wire [ASEL_W-1:0] as_ref1 = aexsel(pg, w0, w1, w2, asel(af1, oh8(eab[3] && (has_modrm || (!pg && w0 == 8'hD7)), eab[2:0]),
                                     {eai[4] && !pg && w0 == 8'hD7, oh8(eai[3], eai[2:0])}, eas, i_sv, i_s, dss));
  wire [ASEL_W-1:0] as_new1 = asel1(aexsele(pg, w0, w1, w2, asele(af1, eab, eai, eas, i_sv, i_s, dss)));
  localparam logic [ASEL_W-1:0] AS_AR = ASEL_W'(7) << AS_AREG;
  always_ff @(posedge clk)
    if (!rst && ir_issue && !ir_bad && !ir_dk && ((as_ref1 ^ as_new1) & ~(as_ref1[AS_AEX] ? '0 : AS_AR)) != '0)
      $fatal(1, "decode: A selects %h differ from %h (op %h %h %h)", as_new1, as_ref1, w0, w1, w2);
`endif

  // ------------------------------------------------------------ A-stage selects
  always_ff @(posedge clk) begin
    if (inject)
      a_sel <= asel1(asele(inj_af, 4'd0, 5'd0, 2'd0, 1'b0, 3'd0, 1'b0));
    else if (!hold_a)
      a_sel <= asel1(seq_more ? asele(uw_na, c_eab, c_eai, c_eas, c_sovr_v, c_sovr, c_dss)
                              : aexsele(pg, w0, w1, w2, asele(af1, eab, eai, eas, i_sv, i_s, dss)));
  end


  // ------------------------------------------------------------ registers
  wire       sk       = cx_sk && !fz_w && !fo_w;
  wire       cpt      = cx_pt;
  // (a pixel or a piece there: nothing else is taken; that is known last and selects last)
  // (behind the instruction: cx_n and cpt come last of all, one level in front of the register)
  wire       n_eoff_g = (capok_b && d_go) || pfx_b;
  wire       n_eoff_s = fz_w || fo_w;
  wire [4:0] n_eoff_e = pc_go ? dk_ie : fz_hit ? fz_end : n_eoff_p;
  wire       n_eoff_x = n_eoff_g && !n_eoff_s;
  wire [4:0] n_eoff_c = cpt ? n_eoff_t : cx_n;
  wire [4:0] n_eoff   = n_eoff_x ? n_eoff_c : n_eoff_e;
  wire [4:0] c_skb    = n_skb;
  // prefix state after a capture (only a skipped prefix) / otherwise
  wire [4:0] pc0  = pcode(f0);
  wire       pcap = capok_i && d_go;
  // The prefix state: what stays without a skipped prefix, and that prefix if there is no rider (rgo:
  // late, selects last).  Neither for a pixel or a piece.
  // (pr_0f already belongs to the next instruction after an issue; only a flush voids it)
  wire       sk_g  = (pcap || use_pfx) && l_sk;
  wire       sk66  = sk_g && pc66(c_skb), sk67 = sk_g && pc67(c_skb), sk0f = sk_g && pc0f(c_skb);
  wire       eos_p = !pcap && (pfx_os || (use_pfx && pc66(pc0)));
  wire       eas_p = !pcap && (pfx_as || (use_pfx && pc67(pc0)));
  wire       p0f_p = !pcap && ((pr_0f && !fl_q) || (use_pfx && l_esc));
  always_ff @(posedge clk) begin
    // position, skipped prefix 
    eoff   <= n_eoff;
    // (pr: not for a piece, which has no prefix in front of it: nothing to clear)
    eo_os  <= cs_d ^ ((sk66 && !rgo) || eos_p);
    eo_as  <= cs_d ^ ((sk67 && !rgo) || eas_p);
    pr_0f  <= (sk0f && !rgo) || p0f_p;
`ifdef SIM
    if (!rst && !flush_front && fo_w && (eos_p || eas_p || p0f_p)) $fatal(1, "decode: a piece behind a prefix");
`endif
    sk_b   <= c_skb;
    pr_n   <= pfx_n + 5'(use_pfx);
    pr_sv  <= pfx_sv   || (use_pfx && pcsg(pc0));
    pr_s   <= (use_pfx && pcsg(pc0)) ? pcsr(pc0) : pfx_s;
    pr_os  <= pfx_os   || (use_pfx && pc66(pc0));
    pr_as  <= pfx_as   || (use_pfx && pc67(pc0));
    pr_lock <= pfx_lock || (use_pfx && pclk(pc0));
    pr_rep <= (use_pfx && pcrp(pc0)) ? {1'b1, pc0[0]} : pfx_rep;
    if (rst || flush_front) begin
      iss_q <= 1'b1; skq <= 1'b0; bad_q <= 1'b0; fl_q <= 1'b1; fz_t <= 1'b0;
    end else begin
      fl_q  <= 1'b0;
      iss_q <= cap;
      // (sk: no pixel or piece; fz_t: none can begin)
      skq   <= sk && (use_pfx || (capok_b && d_go));
      fz_t  <= fz_done || fo_done || (fz_t && !(use_pfx || (capok_b && d_go)));
      bad_q <= bad;
    end
  end
  always_ff @(posedge clk) begin
    if (rst) begin
      a_valid <= 1'b0; a_bad_r <= 1'b0;
      a_af <= '0;
      c_inj <= 1'b0;
    end else begin
      // A-stage uop register
      if (inject) begin
        a_valid    <= 1'b1;
        a_bad_r    <= 1'b0;
        a_af       <= inj_af;
        c_op       <= inject_op;
        c_pg       <= 1'b0;
        c_fzp      <= 1'b0;
        c_rid      <= '0;
        c_fo       <= 1'b0;
        dk_q       <= '0;
        c_modrm    <= 8'h00;
        // (no constants here, so c_imm / c_disp need no synchronous reset: the stall
        // reaches their enables late)
        c_imm      <= inject_imm;
        c_ip_start <= inject_ips;
        c_ip_nx    <= inject_ipn;
        c_sovr_v   <= 1'b0;
        c_rep      <= 2'b00;
        c_os32     <= inject_os32;
        c_as32     <= 1'b0;
        c_lock     <= 1'b0;
        c_ud       <= 1'b0;
        c_eab      <= 4'd0;
        c_eai      <= 5'd0;
        c_eas      <= 2'd0;
        c_pt       <= 1'b0;
        c_inj      <= inject_int;
        c_ecv      <= inject_ecv;
        ucnt       <= inject_cnt;
        c_srdm     <= 6'b000010;
      end else if (!hold_a) begin        // (a kill: just no valid uop, see below)
        if (seq_more) begin
          a_valid <= !a_repkill;
          a_af    <= uw_na;
          if (a_uw[UW_LP_L] && !lpx) ucnt <= ucnt - 5'd1;
        end else begin
          a_valid <= ir_issue && !ir_bad && !(ir_fz2 && fz_al);
          a_bad_r <= ir_issue && (ir_bad || (ir_fz2 && fz_al));
          a_af    <= af1;
          begin   // captured whenever decode may advance; a_valid qualifies
            c_op       <= ir_dk ? k_op : w0;
            dk_q       <= k_dk;
            c_pg       <= pg;
            c_fzp      <= ir_fzp;
            c_fo       <= ir_fo;
            c_modrm    <= ir_dk ? k_mrm : w1;
            c_rid      <= (ir_rid && !ir_two) ? RIDER_W'({ir_h2, rider_nv(rider_dec(rwb))}) : '0;
            c_disp     <= disp;
            c_imm      <= imm;
            ucnt       <= wb[3][4:0];              // ENTER nesting level
            c_ip_start <= st_ip;
            c_ip_nx    <= nx_ip;
            c_sovr_v   <= i_sv;
            c_sovr     <= i_s;
            c_rep      <= i_rep;
            c_os32     <= os32;
            c_as32     <= as32;
            c_lock     <= i_lock;
            c_ud       <= ud;
            c_eab      <= eab;
            c_eai      <= eai;
            c_eas      <= eas;
            c_dss      <= dss;
            c_sreg     <= sreg;
            c_pt       <= ir_pt && !ir_two;
            c_ptgt     <= bpt_rd;              // (the block of the last byte: the predicted one when ir_pt)
            c_bid      <= ir_bid;
            c_inj      <= 1'b0;
            c_srdm     <= 6'b000000;
            if (!pg)
              casez (w0)
                8'b000?_?110: c_srdm <= 6'(1) << w0[4:3];                 // PUSH seg
                8'h8C:        c_srdm <= 6'(1) << w1[5:3];                 // MOV r/m, sreg
                8'h9A:        c_srdm <= 6'b000010;                        // CALL far: push CS
                8'hFF:        c_srdm <= (w1[5:3] == 3'd3) ? 6'b000010 : 6'b000000;
                default: ;
              endcase
            else
              case (w0)
                8'hA0: c_srdm <= 6'b010000;                               // PUSH FS
                8'hA8: c_srdm <= 6'b100000;                               // PUSH GS
                default: ;
              endcase
          end
        end
      end
      if (kill_a && !inject) begin a_valid <= 1'b0; a_bad_r <= 1'b0; end
    end
  end
  // ------------------------------------------------------------ dispatch table read (D1)
  wire [7:0] f1    = fw[1];
  wire       grp1  = pg1 ? (f0 == 8'h00 || f0 == 8'h01 || f0 == 8'hBA) : (f0[7:4] == 4'hF && f0[2:1] == 2'b11);
  wire       m3_1  = (f1[7:6] == 2'd3);
  // x87 (HAS_FPU, CR0.EM = TS = 0): a memory form {op[2:0], reg} at 0F (E0 + op[2:0] * 4 + reg / 2)
  // with mod3 = reg[0]; the register forms at 0F 38, FNSTSW AX (DF E0) at 0F 38 mod3; a real
  // 0F 38 / E0-FF reads 0F 3F (#UD), as 0F 40-7F does
  wire       esc1  = HAS_FPU && !pg1 && (f0[7:3] == 5'b11011) && !fpnm;
  wire       ud1   = pg1 && (f0[7:6] == 2'b01 || f0[7:5] == 3'b111 || f0 == 8'h38);
  // Each kind of entry is looked up by itself, from the instruction bytes alone; the kind selects
  // last, since the slow parts are the bytes (behind eoff) and the pieces' comparison.
  wire [2:0] gsl1  = {pg1, pg1 ? f0[1] : f0[3], f0[0]};           // gsel1 where grp1 is set
  wire       esa1  = (f0[2:0] == 3'd7) && (f1 == 8'hE0);
  // The three large ones as shallow trees: the table by six bits (one LUT), then 4:1 multiplexers.
  typedef logic [63:0] dt64_t;
  logic [DISP_W-1:0] dt_n, dt_g, dt_m;
  wire [1:0]         dt_pp = {pm, pg1};
  genvar dtb, dth;
  generate
    for (dtb = 0; dtb < DISP_W; dtb = dtb + 1) begin : g_dt
      logic [31:0] n;                                // {pm, page, opcode[7:5]}: index opcode[4:0], mod3
      logic [7:0]  nn;
      for (dth = 0; dth < 32; dth = dth + 1) begin : g_n
        localparam dt64_t T = DISP_P[dtb][dth*64 +: 64];
        assign n[dth] = T[{f0[4:0], m3_1}];
      end
      for (dth = 0; dth < 8; dth = dth + 1) begin : g_nn
        assign nn[dth] = n[dth*4 + 32'(f0[6:5])];
      end
      assign dt_n[dtb] = f0[7] ? (dt_pp[1] ? (dt_pp[0] ? nn[7] : nn[5]) : (dt_pp[0] ? nn[3] : nn[1]))
                             : (dt_pp[1] ? (dt_pp[0] ? nn[6] : nn[4]) : (dt_pp[0] ? nn[2] : nn[0]));
      // {pm, 101, gsl1[2]}: index gsl1[1:0], reg, mod3
      localparam dt64_t G0 = DISP_P[dtb][{5'b01010, 6'd0} +: 64], G1 = DISP_P[dtb][{5'b01011, 6'd0} +: 64], G2 = DISP_P[dtb][{5'b11010, 6'd0} +: 64], G3 = DISP_P[dtb][{5'b11011, 6'd0} +: 64];
      wire [5:0] gi = {gsl1[1:0], f1[5:3], m3_1};
      assign dt_g[dtb] = pm ? (pg1 ? G3[gi] : G2[gi]) : (pg1 ? G1[gi] : G0[gi]);
      localparam dt64_t M0 = DISP_P[dtb][{5'b01111, 6'd0} +: 64], M1 = DISP_P[dtb][{5'b11111, 6'd0} +: 64];
      wire [5:0] mi = {f0[2:0], f1[5:3]};
      assign dt_m[dtb] = pm ? M1[mi] : M0[mi];
    end
  endgenerate
  wire [DISP_W-1:0] dt_r = disp_tab({pm, 1'b1, 8'h38, esa1});
  wire [DISP_W-1:0] dt_u = disp_tab({pm, 1'b1, 8'h3F, m3_1});
  // (the second of two, a pixel or a piece: known from registers)
  wire [DISP_W-1:0] dt_nop = disp_tab({pm, 1'b0, 8'h90, 1'b0});
  wire [DISP_W-1:0] dt_x = disp_tab({pm, 3'b101, 3'd7, 1'b0, fp_2nd, fp_pr, 1'b0});
  wire [DISP_W-1:0] dt_d = disp_tab({pm, 3'b101, 3'd7, dk_c});
  wire [DISP_W-1:0] dt_f = disp_tab({pm, 3'b101, 3'd7, 1'b1, fo_k, 1'b0});
  wire       dt_xs = fp_v;
  wire [DISP_W-1:0] dt_e = dt_xs ? dt_x : fo_on ? dt_f : dt_d;   // (all from registers)
  wire       dt_es = dt_xs || fo_w;
  wire [DISP_W-1:0] dt_i = ({DISP_W{grp1}} & dt_g) | ({DISP_W{esc1 && !m3_1}} & dt_m) | ({DISP_W{esc1 && m3_1}} & dt_r) |
                           ({DISP_W{ud1}} & dt_u)  | ({DISP_W{!(grp1 || esc1 || ud1)}} & dt_n);
  // ------------------------------------------------------------ D1 -> D2
  // What D1 takes goes to IR if that is free or issuing, else it waits in dsk; D1 takes nothing while dsk is
  // full (d_go).  dsk loads whenever it is empty, IR whenever it is free or issuing: the stalls of the later
  // stages decide which of the two counts (sk_v) and enable IR, no more.  No clock is lost: dsk moves to IR
  // in the cycle IR issues, and D1 goes on in the next.
  typedef struct packed {
    logic [15:0][7:0]  wb;
    logic              m, d4, sibp;
    logic [2:0]        immc, ipos;
    logic              pg, os, as, sv, lock;
    logic [2:0]        s;
    logic [1:0]        rep;
    logic [3:0]        b0;
    logic [5:0]        soff;
    logic [4:0]        iend, ie1;
    logic              bad, pt, fz, fzp, fz2, fo, dk;
    logic [5:0]        dki;
    logic [7:0]        np;
    logic [2:0]        off, rk;
    logic              rid, two;
    logic [DISP_W-1:0] dt;
  } dent_t;
  dent_t dn, dsk, im;
  wire         ie_s = bad_q || fp_v || fo_w;             // no plain instruction
  wire  [4:0]  ie_e = fp_v ? fp0.iend : bad_q ? badpos + 5'd1 : dk_ie;
  always_comb begin
      dn.wb[0]   = fw[0];
      dn.m       = (lf.la != 2'd0);
      dn.sibp    = as1 && (lf.la != 2'd0) && f1s;
      dn.d4      = lf.l4d;
      dn.immc    = lf.immc;
      dn.pg      = pg1;
      dn.os      = os1;
      dn.as      = as1;
      dn.sv      = pfx_sv;
      dn.rep     = pfx_rep;
      dn.lock    = pfx_lock;
      dn.soff    = {3'd0, off} - {1'b0, pfx_n};
      for (int k = 1; k < 16; k++) dn.wb[k] = fw[k];
      dn.dk = 1'b0; dn.dki = dk_id(dk_s);
      dn.ipos = (lf.immc == 3'd4) ? {os1, 2'b01} | {1'b0, !os1, 1'b0} : {lf.l4d, 2'd1} + {1'b0, lf.la};
      dn.s        = pfx_s;
      dn.b0      = hbid + {3'd0, cb};
      dn.iend    = ie_e;
      dn.pt      = 1'b0;
      dn.ie1     = iend;
      dn.np      = cb ? qnp[1] : qnp[0];
      dn.off     = off;
      dn.rid     = 1'b0;                    // (iend, pt, rid, two: late, below)
      dn.rk      = 3'({1'b0, lf.la} + {1'b0, lf.lb} + {1'b0, {1'b0, lf.l4d} + {1'b0, lf.l4i}, 2'b00});
      dn.bad     = bad_q || (fo_w && !(fo_on ? fo_m : dk_m));
      if (fp_v) begin
        // as an instruction 0F 10 - 16 (never dispatched there) with modrm + SIB [ESI+EBX] and an imm32
        dn.wb[0] = {5'b0001_0, fp_2nd, fp0.s, 1'b0}; dn.wb[1] = 8'h04; dn.wb[2] = 8'h1E;
        for (int k = 0; k < 4; k++) dn.wb[3 + k] = fp0.d[k*8 +: 8];
        dn.m = 1'b1; dn.sibp = 1'b1; dn.d4 = 1'b0; dn.immc = 3'd3; dn.ipos = 3'd3;
        dn.pg = 1'b1; dn.os = 1'b1; dn.as = 1'b1; dn.sv = 1'b0; dn.rep = 2'b00; dn.lock = 1'b0;
        dn.b0 = fp0.b0; dn.soff = {3'd0, fp0.off}; dn.bad = 1'b0; dn.fz = 1'b1;
        dn.fzp = fp_pr; dn.fz2 = fp_2nd; dn.fo = 1'b0;
      end else begin
        dn.fz = 1'b0; dn.fzp = 1'b0; dn.fz2 = 1'b0; dn.fo = 1'b0;
        if (dk_w && !bad_q) begin
          // (its bytes stay as they are: D2 takes it apart by its number)
          dn.dk = 1'b1; dn.fz = 1'b1; dn.pg = 1'b1; dn.os = 1'b1;
          dn.m = 1'b1; dn.sibp = (dk_s == DS_S3); dn.d4 = !dk_d8(dk_s); dn.immc = 3'd3; dn.ipos = dk_ip(dk_s);
        end else if (fo_w && !bad_q) begin
          // as an instruction 0F xx (never dispatched there): bit 0 a word, 1 EDX (else ECX), 2 a floor's piece,
          // 3 set (a fused pixel's: not), 5 no step of EBP.  W1 18 / 1A, S3 1C / 1E (the step constant as a disp32;
          // W1: imm8), W2 28 ([ESI+ECX], imm32), S1 2C ([EBX]), S2 2F
          dn.fz = 1'b1; dn.fo = 1'b1;
          dn.pg = 1'b1; dn.os = !fk[FK_S];
          dn.m = 1'b1; dn.sibp = 1'b0; dn.d4 = 1'b1; dn.immc = 3'd0; dn.ipos = 3'd6;
          for (int k = 0; k < 4; k++) dn.wb[2 + k] = fk_s3 ? fw[2 + k] : fw[4 + k];
          dn.wb[0] = {3'b000, 3'b111, fw[7][1], 1'b0};
          dn.wb[1] = 8'h83;
          if (fk_w1) begin
            dn.wb[0] = {6'b0001_10, fk[FK_B], 1'b0};
            dn.wb[1] = {2'b10, 1'b0, {2{fk[FK_B]}}, 1'b0, fo_cnt[1:0]};     // (the count: 25, 26, 16)
            dn.wb[6] = fk[FK_B] ? fw[10] : 8'h00; dn.immc = 3'd1;
          end
          if (fk[FK_2]) begin
            dn.wb[0] = 8'h28; dn.wb[1] = 8'h04; dn.wb[2] = 8'h0E;
            for (int k = 0; k < 4; k++) dn.wb[3 + k] = fw[5 + k];
            dn.sibp = 1'b1; dn.d4 = 1'b0; dn.immc = 3'd3; dn.ipos = 3'd3;
          end
          if (fk[FK_1]) begin dn.wb[0] = 8'h2C; dn.wb[1] = 8'h33; dn.d4 = 1'b0; end
          if (fk[FK_S]) begin dn.wb[0] = 8'h2F; dn.wb[1] = 8'h93; end
        end
      end
      dn.dt      = '0; dn.two = 1'b0;
  end
  assign im = sk_v ? dsk : dn;
  wire   d_tk  = cap || fp_go || (bad_q && !fp_v && d_go);       // D1 takes one
  // (the late ones: one level, with sk's or the special ones' value selected before)
  wire         im_s  = sk_v || ie_s;
  wire  [4:0]  im_ie = sk_v ? dsk.iend : ie_e;
  wire         im_pt = sk_v && dsk.pt, im_rid = sk_v && dsk.rid, im_two = sk_v && dsk.two;
  wire         dt_ks = dt_es || sk_v || ir_2n;
  wire  [DISP_W-1:0] dt_k = ir_2n ? dt_nop : sk_v ? dsk.dt : dt_e;
  always_ff @(posedge clk) begin
    if (rst || kill_a) sk_v <= 1'b0;
    else               sk_v <= !ir_den && (sk_v || d_tk);
    if (d_go) begin
      dsk      <= dn;
      dsk.iend <= ie_s ? ie_e : cx_e;
      dsk.pt   <= cpt && !ie_s;
      dsk.rid  <= rgo && !ie_s;
      dsk.two  <= rgo && !rp_ok && !ie_s;
      dsk.dt   <= dt_es ? dt_e : dt_i;
    end
    ir_at <= ir_den && (sk_v || d_tk) && !rst && !kill_a;
    if (rst || kill_a) ir_v <= 1'b0;
    else if (ir_den)   ir_v <= sk_v || d_tk;
    if (ir_dx) begin                             // (the first of two goes: next a NOP with the rider)
      dtab       <= dt_ks ? dt_k : dt_i;
      wb[0]      <= ir_2n ? 8'h90 : im.wb[0];
      ir_m       <= !ir_2n && im.m;
      ir_sibp    <= !ir_2n && im.sibp;
      ir_d4      <= !ir_2n && im.d4;
      ir_immc    <= ir_2n ? 3'd0 : im.immc;
      pg         <= !ir_2n && im.pg;
      os32       <= ir_2n || im.os;
      as32       <= ir_2n || im.as;
      i_sv       <= !ir_2n && im.sv;
      i_rep      <= ir_2n ? 2'b00 : im.rep;
      i_lock     <= !ir_2n && im.lock;
      ir_soff    <= ir_2n ? {1'b0, ir_ie1} : im.soff;
      ir_h2      <= ir_2n;
    end
    if (ir_den) begin
      for (int k = 1; k < 16; k++) wb[k] <= im.wb[k];
      ir_dk <= im.dk; ir_dki <= im.dki; ir_ipos <= im.ipos; i_s <= im.s; ir_b0 <= im.b0; ir_ie1 <= im.ie1;
      ir_np <= im.np; ir_off <= im.off; ir_rk <= im.rk; ir_bad <= im.bad;
      ir_fz <= im.fz; ir_fzp <= im.fzp; ir_fz2 <= im.fz2; ir_fo <= im.fo;
      ir_iend <= im_s ? im_ie : cx_e;
      ir_pt   <= im_s ? im_pt : cpt;
      ir_rid  <= im_s ? im_rid : rgo;
    end
    // (one enable with the clear in it, one last level: rgo and rp_ok are late)
    if (ir_dx || rst || kill_a) ir_two <= !(ir_2n || rst || kill_a) && (im_s ? im_two : (rgo && !rp_ok));
  end
`ifdef SIM
  always_ff @(posedge clk) if (!rst && sk_v && !ir_v) $fatal(1, "decode: an instruction waits behind an empty IR");
`endif
endmodule

// Entry [len - 1] of a table with an entry per length, len = 1 + la + lb + 4 * (d4 + i4): three
// levels of 4:1 multiplexers, one 6-input LUT each (kept apart, else Quartus 17 makes four)
module tetrium_lsel (
    input  logic [14:0] v,
    input  logic        d4, i4,
    input  logic [1:0]  la, lb,
    output logic        y
);
  (* keep = "true" *) wire [6:0] s4;
  (* keep = "true" *) wire [3:0] sa;
  genvar j;
  generate
  for (j = 0; j < 7; j = j + 1) begin : g_4
    assign s4[j] = (d4 && i4) ? v[j + 8] : (d4 || i4) ? v[j + 4] : v[j];
  end
  for (j = 0; j < 4; j = j + 1) begin : g_a
    assign sa[j] = la[1] ? (la[0] ? s4[j + 3] : s4[j + 2]) : (la[0] ? s4[j + 1] : s4[j]);
  end
  endgenerate
  assign y = lb[1] ? (lb[0] ? sa[3] : sa[2]) : (lb[0] ? sa[1] : sa[0]);
endmodule
