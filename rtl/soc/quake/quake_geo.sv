// SPDX-License-Identifier: GPL-3.0-or-later
//
// Quake geometry unit (experimental): a small 32-bit processor with single precision add and multiply.
// Its program (rtl/draw/geo/*.gas) clips and projects Quake's edges, finds the visible spans and will
// draw monster triangles. It reads commands and data from the main memory, through the L2 cache.
//
// Registers (32-bit writes, quake_l2_port.sv): 8 command list address (64 KB aligned; restarts the
// list and the program, only while idle), 9 doorbell: 32-bit words in the list so far, 10 stop and set the address for
// the program, 11 next program word, 12 start at 0.
//
// 64 registers (r0 = 0). Local memory: 4K words, addressed in 16-bit units.
// FMUL with bit 0: integer, 27 bits signed each, low 32 bits of the product. SYS: 1 list position done,
// 9 a word for the drawing unit (its register in [7:4]), 2 return address, 4 list address, 32 its busy bit.
//   F  program memory   I  decode, registers' address, waits   O  operands (with forwarding)
//   E  integer, compare, local memory address, first stage of the others
// Results after 1 (integer), 2 (load, ROT), 3 (FTOI) or 5 (FADD, FMUL) clocks; the unit waits for them
// by itself. Branches: free if not taken; taken 3 clocks, 1 if marked likely (then 3 if not taken).
// Single precision, round to nearest even; no denormals, infinities or NaNs.
module quake_geo (
    input  logic        clk,
    input  logic        reset,
    input  logic        en,
    input  logic        reg_we,
    input  logic [2:0]  reg_a,          // registers 8..15
    input  logic [31:0] reg_d,
    output logic        busy,

    // spans for quake_draw.sv
    output logic        m_v,
    output logic [3:0]  m_a,
    output logic [31:0] m_d,
    input  logic        m_rdy,
    input  logic        d_busy,

    // main memory: one request at a time, held until u_ack; reads return in order
    output logic        u_req,
    output logic        u_we,
    output logic        u_st,           // data that never changes: L1 needn't be asked
    output logic [24:0] u_addr,         // 64-bit words
    output logic [3:0]  u_burst,
    output logic [63:0] u_din,
    output logic [7:0]  u_be,
    input  logic        u_ack,
    input  logic        u_valid,
    input  logic [63:0] u_data
);
    typedef enum logic [4:0] {
        NOP, ADD, SUB, AND, OR, XOR, ADDI, LUI, MIN, MAX, FKEY, ROT, FTOI, LD, LDH, ST, STH,
        FADD, FSUB, FMUL, BEQ, BNE, BLT, BGE, BLTU, BGEU, JAL, JR, MRD, MWR, MWAIT, SYS
    } op_t;
    typedef enum logic [2:0] {W_ALU, W_LD, W_ROT, W_FI, W_FA, W_FM} src_t;
    typedef struct packed {logic v; logic [5:0] rd; src_t s;} wb_t;

    // ------------------------------------------------------------------ registers
    logic [27:16] r_ring;
    logic [15:0]  r_wp, r_rp;
    logic [10:0]  pg_a;
    logic         pg_we, run, start;
    logic [31:0]  pg_d;
    always_ff @(posedge clk) begin
        pg_we <= 1'b0;
        start <= 1'b0;
        if (pg_we) pg_a <= pg_a + 11'd1;
        if (en && reg_we) begin
            case (reg_a)
                3'd0: begin r_ring <= reg_d[27:16]; r_wp <= '0; start <= run; end
                3'd1: r_wp <= reg_d[15:0];
                3'd2: begin run <= 1'b0; pg_a <= reg_d[10:0]; end
                3'd3: begin pg_we <= 1'b1; pg_d <= reg_d; end
                3'd4: begin run <= 1'b1; start <= 1'b1; end
                default: ;
            endcase
        end
        busy <= run && (r_wp != r_rp);
        if (reset) begin run <= 1'b0; r_wp <= '0; end
    end

    // ------------------------------------------------------------------ F
    (* ramstyle = "M10K, no_rw_check" *) logic [31:0] im [0:2047];
    logic [31:0] ir;
    logic [10:0] pc, i_pc1, o_pc1, f_pc;
    logic        i_v, stall, i_jmp, e_red;
    logic [10:0] i_tgt, e_tgt;
    assign f_pc = e_red ? e_tgt : i_jmp ? i_tgt : pc;
    always_ff @(posedge clk) begin
        if (pg_we) im[pg_a] <= pg_d;
        if (!stall || e_red) ir <= im[f_pc];
    end
    always_ff @(posedge clk) begin
        if (!stall || e_red) begin
            pc    <= f_pc + 11'd1;
            i_pc1 <= f_pc + 11'd1;
            i_v   <= run;
        end
        if (!run || start) begin pc <= '0; i_v <= 1'b0; end
    end

    // ------------------------------------------------------------------ I
    op_t         i_op;
    logic [5:0]  i_rd, i_ra, i_rb;
    logic        i_br, i_wr, i_ub, i_mem;
    logic [2:0]  i_lat;
    src_t        i_src;
    wb_t  [6:0]  wbs;                   // who delivers a result now (0), in 1, 2 ... clocks
    logic [2:0]  mq_n;                  // requests waiting for the memory
    logic        rd_busy, o_mem, e_mem;
    logic        sc_busy, sc_we;        // quake_scan at work
    logic [31:0] sc_q;
    assign i_op  = op_t'(ir[31:27]);
    assign i_rd  = ir[26:21];
    assign i_ra  = ir[20:15];
    assign i_rb  = ir[14:9];
    assign i_br  = (i_op == BEQ) || (i_op == BNE) || (i_op == BLT) || (i_op == BGE) || (i_op == BLTU) || (i_op == BGEU);
    assign i_mem = (i_op == MRD) || (i_op == MWR);
    assign i_tgt = {ir[3], ir[26:21], ir[8:5]};
    assign i_jmp = i_v && !stall && ((i_br && ir[4]) || (i_op == JAL));
    always_comb begin
        i_lat = 3'd1;
        i_src = W_ALU;
        case (i_op)
            LD, LDH:    begin i_lat = 3'd2; i_src = W_LD; end
            ROT:        begin i_lat = 3'd2; i_src = W_ROT; end
            FTOI:       begin i_lat = 3'd3; i_src = W_FI; end
            FADD, FSUB: begin i_lat = 3'd5; i_src = W_FA; end
            FMUL:       begin i_lat = 3'd5; i_src = W_FM; end
            default: ;
        endcase
        i_wr = !(i_br || i_mem || (i_op == NOP) || (i_op == ST) || (i_op == STH) || (i_op == MWAIT) ||
                 (i_op == JR) || ((i_op == SYS) && ir[0]) || (i_op == JAL)) && (i_rd != '0);
        i_ub = i_br || i_mem || (i_op == ADD) || (i_op == SUB) || (i_op == AND) || (i_op == OR) || (i_op == XOR) ||
               (i_op == MIN) || (i_op == MAX) || (i_op == ST) || (i_op == STH) || (i_op == FADD) ||
               (i_op == FSUB) || (i_op == FMUL);
        stall = wbs[i_lat + 3'd1].v && i_wr;
        for (int j = 2; j < 7; j++)
            if (wbs[j].v && ((wbs[j].rd == i_ra) || (i_ub && (wbs[j].rd == i_rb)) || (i_wr && (wbs[j].rd == i_rd) && (3'(j) > i_lat))))
                stall = 1'b1;
        if (i_mem && (mq_n >= 3'd2)) stall = 1'b1;
        if ((i_op == MWAIT) && ((mq_n != '0) || rd_busy || o_mem || e_mem)) stall = 1'b1;
        if ((i_op == SYS) && ir[0] && !m_rdy) stall = 1'b1;
        if ((i_op == SYS) && ir[8] && !ir[0] && (sc_busy || sc_we || (o_v && (o_op == SYS) && o_i[8] && o_i[0]))) stall = 1'b1;
        if (!i_v) stall = 1'b0;
    end

    (* ramstyle = "M10K, no_rw_check" *) logic [31:0] rfa [0:63];
    (* ramstyle = "M10K, no_rw_check" *) logic [31:0] rfb [0:63];
    logic [31:0] rqa, rqb, r1, r2, wb_in;
    wb_t         w1, w2;
    initial for (int i = 0; i < 64; i++) begin rfa[i] = '0; rfb[i] = '0; end
    always_ff @(posedge clk) begin
        if (w1.v) begin rfa[w1.rd] <= r1; rfb[w1.rd] <= r1; end
        if (!stall) begin rqa <= rfa[i_ra]; rqb <= rfb[i_rb]; end
    end

    // ------------------------------------------------------------------ O
    op_t         o_op;
    logic        o_v, o_jal;
    logic [5:0]  o_ra, o_rb;
    logic [2:0]  o_lat;
    logic [20:0] o_i;                   // ir[20:0]
    logic [5:0]  o_rd;
    logic        o_br, o_wr;
    logic [31:0] fa, fb, o_imm;
    logic [10:0] link;
    assign fa = (wbs[0].v && (wbs[0].rd == o_ra)) ? wb_in : (w1.v && (w1.rd == o_ra)) ? r1 :
                (w2.v && (w2.rd == o_ra)) ? r2 : rqa;
    assign fb = (wbs[0].v && (wbs[0].rd == o_rb)) ? wb_in : (w1.v && (w1.rd == o_rb)) ? r1 :
                (w2.v && (w2.rd == o_rb)) ? r2 : rqb;
    assign o_imm = (o_op == LUI) ? {o_i, 11'd0} :
                   ((o_op == ST) || (o_op == STH)) ? {{17{o_rd[5]}}, o_rd, o_i[8:0]} : {{17{o_i[14]}}, o_i[14:0]};
    assign o_mem = o_v && ((o_op == MRD) || (o_op == MWR));
    always_ff @(posedge clk) begin
        o_v <= i_v && !stall && !e_red;
        if (!stall) begin
            o_op  <= i_op;
            o_ra  <= i_ra;
            o_rb  <= i_rb;
            o_rd  <= i_rd;
            o_i   <= ir[20:0];
            o_lat <= i_lat;
            o_wr  <= i_wr;
            o_br  <= i_br;
            o_jal <= (i_op == JAL);
            o_pc1 <= i_pc1;
        end
        // results on their way
        for (int j = 0; j < 6; j++) wbs[j] <= wbs[j + 1];
        wbs[6] <= '0;
        if (i_v && !stall && !e_red && i_wr) wbs[i_lat] <= '{v: 1'b1, rd: i_rd, s: i_src};
        if (e_red && o_v && o_wr) wbs[o_lat - 3'd1].v <= 1'b0;
        w1 <= wbs[0];
        r1 <= wb_in;
        w2 <= w1;
        r2 <= r1;
        if (!run || start) begin o_v <= 1'b0; wbs <= '0; w1.v <= 1'b0; w2.v <= 1'b0; end
    end

    // ------------------------------------------------------------------ E
    op_t         e_op;
    logic        e_v, e_br, e_like;
    logic [31:0] a, b, im_q, alu;
    logic [14:0] e_i;
    logic [10:0] e_t, e_pc1;
    logic        eq, lt, ltu, take;
    always_ff @(posedge clk) begin
        e_v    <= o_v && !e_red;
        e_op   <= o_op;
        e_br   <= o_br && o_v && !e_red;
        e_like <= o_i[4];
        a      <= fa;
        b      <= fb;
        im_q   <= o_imm;
        e_i    <= o_i[14:0];
        e_t    <= {o_i[3], o_rd, o_i[8:5]};
        e_pc1  <= o_pc1;
        if (o_v && !e_red && o_jal) link <= o_pc1;
        if (!run || start) begin e_v <= 1'b0; e_br <= 1'b0; end
    end
    assign e_mem = e_v && ((e_op == MRD) || (e_op == MWR));
    assign eq  = (a == b);
    assign ltu = (a < b);
    assign lt  = (a[31] != b[31]) ? a[31] : ltu;
    always_comb begin
        case (e_op)
            BEQ:     take = eq;
            BNE:     take = !eq;
            BLT:     take = lt;
            BGE:     take = !lt;
            BLTU:    take = ltu;
            default: take = !ltu;
        endcase
        e_red = (e_br && (take != e_like)) || (e_v && (e_op == JR));
        e_tgt = (e_op == JR) ? a[10:0] : take ? e_t : e_pc1;
    end
    wire [31:0] ad_b = ((e_op == ADDI)) ? im_q : (e_op == SUB) ? ~b : b;
    wire [31:0] sum  = a + ad_b + 32'(e_op == SUB);
    always_comb
        case (e_op)
            AND:     alu = a & b;
            OR:      alu = a | b;
            XOR:     alu = a ^ b;
            FKEY:    alu = {a[31], a[30:0] ^ {31{a[31]}}};
            LUI:     alu = im_q;
            MIN:     alu = lt ? a : b;
            MAX:     alu = lt ? b : a;
            SYS:     alu = e_i[8] ? sc_q : e_i[5] ? {31'd0, d_busy} : e_i[2] ? {4'd0, r_ring, 16'd0} : e_i[1] ? {21'd0, link} : {16'd0, r_wp};
            default: alu = sum;
        endcase
    always_ff @(posedge clk) begin
        if (e_v && (e_op == SYS) && e_i[0] && !e_i[3] && !e_i[8]) r_rp <= a[15:0];
        if (en && reg_we && (reg_a == 3'd0) || reset) r_rp <= '0;
    end
    always_ff @(posedge clk) begin
        m_v <= e_v && (e_op == SYS) && e_i[0] && e_i[3];
        m_a <= e_i[7:4];
        m_d <= a;
    end

    // ------------------------------------------------------------------ local memory
    logic [12:0] la;
    logic [1:0]  la_q;
    logic        lh_q;
    logic [63:0] lq, dq;
    logic [3:0]  lwe;
    logic [10:0] da;
    logic        dwe;
    logic [31:0] ld_v;
    wire         l_st = e_v && ((e_op == ST) || (e_op == STH));
    // a line's spans: SYS 257 + 16 n sets its register n, 256 + 16 n reads (waits until it is done)
    logic        sc_ev, sc_mw, sc_mrdy;
    logic [12:0] sc_n;
    logic [10:0] sc_s, sc_t, sc_la, sc_ml;
    logic [31:0] sc_u;
    logic [3:0]  sc_lwe;
    logic [63:0] sc_d;
    logic [24:0] sc_ma;
    assign sc_we = e_v && (e_op == SYS) && e_i[8] && e_i[0];
    always_ff @(posedge clk)
        sc_q <= (o_i[5:4] == 2'd0) ? {sc_ev, 18'd0, sc_n} : (o_i[5:4] == 2'd1) ? {3'd0, sc_t, 5'd0, sc_s, 2'd0} : sc_u;
    quake_scan u_scan (
        .clk(clk), .reset(!run || start), .r_we(sc_we), .r_a(e_i[7:4]), .r_d(a), .busy(sc_busy), .ev(sc_ev), .nsp(sc_n),
        .s(sc_s), .t(sc_t), .u(sc_u), .la(sc_la), .we(sc_lwe), .wd(sc_d), .q(lq),
        .mw(sc_mw), .mw_a(sc_ma), .mw_l(sc_ml), .mw_rdy(sc_mrdy));
    assign la  = sc_busy ? {sc_la, 2'd0} : a[12:0] + im_q[12:0];
    assign lwe = sc_busy ? sc_lwe : !l_st ? 4'd0 : (e_op == ST) ? (la[1] ? 4'b1100 : 4'b0011) : (4'd1 << la[1:0]);
    genvar g;
    generate
    for (g = 0; g < 4; g = g + 1) begin : gen_lm
        quake_geo_ram u_lm (
            .clk(clk), .a_a(la[12:2]), .a_we(lwe[g]), .a_d(sc_busy ? sc_d[16*g +: 16] : ((e_op == ST) && g[0]) ? b[31:16] : b[15:0]), .a_q(lq[16*g +: 16]),
            .b_a(da), .b_we(dwe), .b_d(u_data[16*g +: 16]), .b_q(dq[16*g +: 16]));
    end
    endgenerate
    always_ff @(posedge clk) begin la_q <= la[1:0]; lh_q <= (e_op == LDH); end
    wire [15:0] lhw = lq[{la_q, 4'd0} +: 16];
    assign ld_v = lh_q ? {{16{lhw[15]}}, lhw} : la_q[1] ? lq[63:32] : lq[31:0];

    // ------------------------------------------------------------------ rotate and mask; float to integer
    logic [31:0] ro_d, ro_r, ro_m, ro_v, fi_v, fi_o;
    logic [4:0]  ro_s, ro_lo, ro_hi;
    logic        ro_neg, ro_ce, ro_z, fi_z0, fi_inc;
    wire  [9:0]  fi_s = 10'd158 - {2'b00, a[30:23]} - {{4{e_i[5]}}, e_i[5:0]};
    wire         is_fi = (e_op == FTOI);
    always_ff @(posedge clk) begin
        ro_d   <= is_fi ? {1'b1, a[22:0], 8'd0} : a;
        ro_s   <= is_fi ? fi_s[4:0] : e_i[14:10];
        ro_lo  <= is_fi ? 5'd0 : e_i[9:5];
        ro_hi  <= is_fi ? ~fi_s[4:0] : e_i[4:0];
        ro_neg <= a[31];
        ro_ce  <= e_i[6] || (e_i[7] && a[31]);
        ro_z   <= is_fi && ((fi_s[9:5] != '0) || (a[30:23] == '0));
        fi_z0  <= (a[30:23] == '0);
    end
    assign ro_r = 32'({ro_d, ro_d} >> ro_s);
    assign ro_m = (32'hFFFF_FFFF << ro_lo) & (32'hFFFF_FFFF >> ~ro_hi);
    assign ro_v = ro_z ? 32'd0 : (ro_r & ro_m);
    wire   fi_st = !fi_z0 && (ro_z || |(ro_r & ~ro_m));
    always_ff @(posedge clk) begin
        fi_v   <= ro_neg ? ~ro_v : ro_v;
        fi_inc <= ro_neg ? (ro_ce || !fi_st) : (ro_ce && fi_st);
    end
    assign fi_o = fi_v + 32'(fi_inc);

    // ------------------------------------------------------------------ add
    logic [30:0] f1_l;
    logic [23:0] f1_s;
    logic [4:0]  f1_d;
    logic        f1_sg, f1_sub, f2_sg, f2_sub, f3_sg, f4_sg;
    logic [7:0]  f2_e, f3_e;
    logic [9:0]  f4_e;
    logic [23:0] f2_l;
    logic [26:0] f2_s;
    logic [27:0] f3_m, f4_m;
    logic [4:0]  lz;
    logic        f4_z;
    wire         sb  = b[31] ^ (e_op == FSUB);
    wire         agt = (a[30:0] >= b[30:0]);
    wire  [7:0]  dab = a[30:23] - b[30:23], dba = b[30:23] - a[30:23];
    wire  [7:0]  df  = agt ? dab : dba;
    wire  [22:0] sm  = agt ? b[22:0] : a[22:0];
    wire         snz = agt ? (b[30:23] != '0) : (a[30:23] != '0);
    wire  [53:0] al  = {f1_s, 30'd0} >> f1_d;
    always_ff @(posedge clk) begin
        f1_l   <= agt ? a[30:0] : b[30:0];
        f1_sg  <= agt ? a[31] : sb;
        f1_sub <= a[31] ^ sb;
        f1_s   <= snz ? {1'b1, sm} : 24'd0;
        f1_d   <= (df > 8'd27) ? 5'd27 : df[4:0];
        f2_l   <= {f1_l[30:23] != '0, f1_l[22:0]};
        f2_e   <= f1_l[30:23];
        f2_s   <= {al[53:28], |al[27:0]};
        f2_sg  <= f1_sg;
        f2_sub <= f1_sub;
        f3_m   <= f2_sub ? ({1'b0, f2_l, 3'd0} - {1'b0, f2_s}) : ({1'b0, f2_l, 3'd0} + {1'b0, f2_s});
        f3_e   <= f2_e;
        f3_sg  <= f2_sg;
        f4_m   <= f3_m << lz;
        f4_e   <= {2'd0, f3_e} + 10'd1 - {5'd0, lz};
        f4_z   <= (f3_m == '0);
        f4_sg  <= f3_sg && (f3_m != '0);
    end
    always_comb begin
        lz = 5'd27;
        for (int i = 0; i < 28; i++) if (f3_m[i]) lz = 5'(27 - i);
    end
    wire         fa_up = f4_m[3] && (f4_m[4] || |f4_m[2:0]);
    // f4_m[27] = 1: mantissa [26:4]; a carry out of the mantissa makes it 1.0 and the exponent + 1
    wire  [32:0] fa_rm = {f4_e, f4_m[26:4]} + 33'(fa_up);
    wire  [31:0] fa_o  = (f4_z || f4_e[9] || (f4_e == '0)) ? {f4_sg && !f4_z, 31'd0} : {f4_sg, fa_rm[30:0]};

    // ------------------------------------------------------------------ multiply
    logic signed [26:0] m1_a, m1_b;     // 24-bit mantissas, or integers (IMUL)
    logic        m1_i, m2_i, m3_i, m4_i;
    logic        m1_s, m2_s, m3_s, m4_s, m1_z, m2_z, m3_z, m4_z;
    logic [9:0]  m1_e, m2_e, m3_e, m4_e;
    (* multstyle = "dsp" *) logic signed [53:0] m2_p;
    logic [53:0] m3_p;
    logic [22:0] m4_m;
    logic        m4_up;
    always_ff @(posedge clk) begin
        m1_a <= e_i[0] ? a[26:0] : {4'd1, a[22:0]};
        m1_b <= e_i[0] ? b[26:0] : {4'd1, b[22:0]};
        {m4_i, m3_i, m2_i, m1_i} <= {m3_i, m2_i, m1_i, e_i[0]};
        m1_e <= {2'b00, a[30:23]} + {2'b00, b[30:23]} - 10'd127;
        m1_s <= a[31] ^ b[31];
        m1_z <= (a[30:23] == '0) || (b[30:23] == '0);
        m2_p <= m1_a * m1_b;
        {m2_e, m2_s, m2_z} <= {m1_e, m1_s, m1_z};
        m3_p <= m2_p;
        {m3_e, m3_s, m3_z} <= {m2_e, m2_s, m2_z};
        m4_m <= m3_p[47] ? m3_p[46:24] : m3_p[45:23];
        m4_up <= m3_p[47] ? (m3_p[23] && (m3_p[24] || |m3_p[22:0])) : (m3_p[22] && (m3_p[23] || |m3_p[21:0]));
        m4_e <= m3_e + 10'(m3_p[47]);
        {m4_s, m4_z} <= {m3_s, m3_z};
        if (m3_i) begin
            {m4_e, m4_m} <= {1'b0, m3_p[31:0]};
            m4_up <= 1'b0;
        end
    end
    wire [32:0] fm_r = {m4_e, m4_m} + 33'(m4_up);
    wire [31:0] fm_o = m4_i ? fm_r[31:0] : (m4_z || m4_e[9] || (m4_e == '0)) ? {m4_s, 31'd0} : {m4_s, fm_r[30:0]};

    always_comb
        case (wbs[0].s)
            W_LD:    wb_in = ld_v;
            W_ROT:   wb_in = ro_v;
            W_FI:    wb_in = fi_o;
            W_FA:    wb_in = fa_o;
            W_FM:    wb_in = fm_o;
            default: wb_in = alu;
        endcase

    // ------------------------------------------------------------------ main memory
    // Requests are done in order. MRD: ra = byte address, rb = local address, imm = 64-bit words (1..8),
    // + 16 for data that never changes. Two reads can be on their way, so the next one overlaps.
    typedef struct packed {logic st; logic we; logic [24:0] a; logic [10:0] l; logic [3:0] n;} mq_t;
    mq_t         mq [0:3];
    logic [1:0]  mq_wp, mq_rp;
    mq_t         mh, cur;
    logic        cur_v, w_rd, rd_go;
    logic [10:0] rl, rl2;               // where the next word read goes; the read after this one
    logic [3:0]  rn, rn2;               // words still to come
    assign mh = mq[mq_rp];
    assign sc_mrdy = (mq_n < 3'd3) && !e_mem;
    assign rd_busy = cur_v || (rn != '0);
    assign da  = cur_v && cur.we ? cur.l : rl;
    assign dwe = u_valid && (rn != '0);
    wire   mq_pop = !cur_v && (mq_n != '0) && ((rn == '0) || (!mh.we && (rn2 == '0)));
    wire   rd_end = dwe && (rn == 4'd1);
    always_ff @(posedge clk) begin
        if (e_mem || sc_mw) begin
            mq[mq_wp] <= sc_mw ? {2'b01, sc_ma, sc_ml, 4'd1} : {e_i[4], (e_op == MWR), a[27:3], b[12:2], e_i[3:0]};
            mq_wp <= mq_wp + 2'd1;
        end
        mq_n <= mq_n + 3'(e_mem || sc_mw) - 3'(mq_pop);
        if (dwe) begin rl <= rl + 11'd1; rn <= rn - 4'd1; end
        if (rd_end) begin rl <= rl2; rn <= rn2; rn2 <= '0; end
        w_rd <= 1'b0;
        if (mq_pop) begin
            mq_rp <= mq_rp + 2'd1;
            cur   <= mh;
            cur_v <= 1'b1;
            w_rd  <= 1'b1;
            if (!mh.we) begin
                if ((rn == '0) || rd_end) begin rl <= mh.l; rn <= mh.n; end
                else begin rl2 <= mh.l; rn2 <= mh.n; end
                w_rd    <= 1'b0;
                u_req   <= 1'b1;
                u_we    <= 1'b0;
                u_st    <= mh.st;
                u_addr  <= mh.a;
                u_burst <= mh.n;
            end
        end
        if (cur_v && cur.we && !u_req && !w_rd) begin          // dq holds the word
            u_req   <= 1'b1;
            u_we    <= 1'b1;
            u_addr  <= cur.a;
            u_burst <= 4'd1;
            u_din   <= dq;
            cur.a   <= cur.a + 25'd1;
            cur.l   <= cur.l + 11'd1;
            cur.n   <= cur.n - 4'd1;
        end
        if (u_req && u_ack) begin
            u_req <= 1'b0;
            w_rd  <= 1'b1;
            if (!cur.we || (cur.n == '0)) begin cur_v <= 1'b0; w_rd <= 1'b0; end
        end
        if (!run) begin mq_n <= '0; mq_wp <= '0; mq_rp <= '0; cur_v <= 1'b0; u_req <= 1'b0; rn <= '0; rn2 <= '0; end
    end
    assign u_be = 8'hFF;
endmodule

// 2K x 16, two ports
module quake_geo_ram (
    input  logic        clk,
    input  logic [10:0] a_a, b_a,
    input  logic        a_we, b_we,
    input  logic [15:0] a_d, b_d,
    output logic [15:0] a_q, b_q
);
`ifdef VERILATOR
    logic [15:0] m [0:2047];
    always_ff @(posedge clk) begin
        if (a_we) m[a_a] <= a_d;
        a_q <= m[a_a];
        if (b_we) m[b_a] <= b_d;
        b_q <= m[b_a];
    end
`else
    altsyncram #(
        .operation_mode("BIDIR_DUAL_PORT"), .width_a(16), .widthad_a(11), .numwords_a(2048),
        .width_b(16), .widthad_b(11), .numwords_b(2048), .width_byteena_a(1), .width_byteena_b(1),
        .outdata_reg_a("UNREGISTERED"), .outdata_reg_b("UNREGISTERED"), .address_reg_b("CLOCK0"),
        .indata_reg_b("CLOCK0"), .wrcontrol_wraddress_reg_b("CLOCK0"), .ram_block_type("M10K"),
        .read_during_write_mode_mixed_ports("DONT_CARE"), .intended_device_family("Cyclone V"),
        .lpm_type("altsyncram"), .power_up_uninitialized("FALSE")
    ) u (
        .clock0(clk), .address_a(a_a), .address_b(b_a), .wren_a(a_we), .wren_b(b_we), .data_a(a_d), .data_b(b_d),
        .q_a(a_q), .q_b(b_q), .aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0),
        .byteena_a(1'b1), .byteena_b(1'b1), .clock1(1'b1), .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1),
        .clocken3(1'b1), .eccstatus(), .rden_a(1'b1), .rden_b(1'b1)
    );
`endif
endmodule
