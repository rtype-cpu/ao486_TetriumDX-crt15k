// SPDX-License-Identifier: GPL-3.0-or-later
//
// Quake geometry unit: a picture line's visible spans (experimental). It works in quake_geo.sv's local
// memory while the program waits: the active edges and the line's new edges from left to right, the list
// of surfaces under the current point, nearest first, and the edges' places in the next line.
// The program sorts the new edges and compares surfaces with equal keys (ev, then go on with r_a 5 or 6).
//
// Local memory (64-bit words): an edge {step, u}, {-, last line [30:16], begins [31], surface [12:2]};
// a surface {depth of nesting [15:13] and first span [12:0], key, previous, next}. Surface 1 is the
// background. A span: {next span, pixels [31:20], y [19:10], x [9:0]}.
module quake_scan #(
    parameter int NEWL = 11'h6C0,
    parameter int MAXA = 316                // room for active edges, words
) (
    input  logic        clk,
    input  logic        reset,
    input  logic        r_we,
    input  logic [3:0]  r_a,                // 0 y; 1 left, right; 2 spans; 3 lists; 4 a line; 5, 6 go on
    input  logic [31:0] r_d,
    output logic        busy,
    output logic        ev,                 // surfaces s and t have the same key
    output logic [12:0] nsp,
    output logic [10:0] s, t,
    output logic [31:0] u,
    // local memory
    output logic [10:0] la,
    output logic [3:0]  we,
    output logic [63:0] wd,
    input  logic [63:0] q,
    // a word to the main memory
    output logic        mw,
    output logic [24:0] mw_a,
    output logic [10:0] mw_l,
    input  logic        mw_rdy
);
    typedef enum logic [5:0] {
        IDLE, G1, G2, G3, G4, PICK, W1, SF, DO, OUT, OUT2, R1, R2, SP2, SP3, SP4, T1, T2, T0, T0B,
        F1, F2, F3, EQ, I1, I2, I3, SR1, SR2, SR3, SR4, PL1, E0, C1, C2, C4
    } st_t;
    typedef enum logic [1:0] {RM, INS, LAST} md_t;
    st_t         st;
    md_t         md;
    logic [31:0] ua, sa, un, sn, su, u2, pu, w2;
    logic [63:0] rec, r0;
    logic [10:0] pa, pn, io, ib, iob, lim, top, rpv, ow, ebp;
    logic [15:0] tk;
    logic [11:0] last, iu, x0, xr;
    logic [9:0]  v;
    logic [15:0] rq;
    logic [24:0] spa;
    logic        sel, gone, full;
    localparam logic [31:0] BIG = 32'h7FFF_FFFF;
    localparam logic [10:0] BG = 11'd1;

    wire         new1 = !($signed(ua) < $signed(un));
    wire  [15:0] key = rec[47:32];
    wire  [10:0] nx = rec[12:2], pv = rec[28:18];
    wire         lead = w2[31];
    wire  [2:0]  nest = rec[63:61];     // signed: an end without a beginning counts down, line after line, to -3
    wire         span = (last < iu);
    wire         f_lt = $signed(key) < $signed(q[47:32]);
    wire         f_eq = (key == q[47:32]);
    assign s = w2[12:2];
    assign mw = (st == SP4) && mw_rdy;
    assign mw_a = spa;
    assign mw_l = ebp;

    always_comb begin
        la = t;
        we = 4'd0;
        wd = {su, u2};
        case (st)
            G1:   begin la = BG; we = 4'b0011; wd = {48'd0, 16'd4} | {32'd0, 16'd4, 16'd0}; end
            G2:   la = pa;
            G3:   la = pn;
            PICK: la = {new1 ? pn[10:1] : pa[10:1], 1'b1};
            W1:   la = q[12:2];
            SF:   la = sel ? pn : pa;
            DO:   begin la = s; we = 4'b1000; wd[63:48] = {lead ? nest + 3'd1 : (nest == 3'd5) ? nest : nest - 3'd1, rec[60:48]}; end
            OUT:  begin la = io; we = {4{!gone && !full && (!($signed(u2) < $signed(pu)) || (io == iob))}}; end
            OUT2: begin la = {ow[10:1], 1'b1}; we = 4'hF; wd = {32'd0, w2}; end
            R1:   begin la = nx; we = 4'b0010; wd[31:16] = {3'd0, pv, 2'd0}; end
            R2:   begin la = pv; we = 4'b0001; wd[15:0] = {3'd0, nx, 2'd0}; end
            T0, E0: la = top;
            SP2:  begin la = top; we = 4'b1000; wd[63:48] = {q[63:61], nsp + 13'd1}; end
            SP3:  begin la = top; we = 4'b1000; wd[63:48] = {rq[15:13], nsp + 13'd1}; end
            SP4:  begin la = ebp; we = {4{mw_rdy}}; wd = {19'd0, rq[12:0], iu - last, v, last[9:0]}; end
            T1:   la = nx;
            F2:   la = q[12:2];
            F3:   la = q[12:2];
            I1:   begin la = s; we = 4'b0011; wd[31:0] = {3'd0, rpv, 2'd0, 3'd0, t, 2'd0}; end
            I2:   begin we = 4'b0010; wd[31:16] = {3'd0, s, 2'd0}; end
            I3:   begin la = rpv; we = 4'b0001; wd[15:0] = {3'd0, s, 2'd0}; end
            SR1:  la = t - 11'd2;
            SR2:  la = t - 11'd1;
            SR3:  begin la = {t[10:1], 1'b1}; we = 4'hF; wd = q; end
            SR4:  begin we = 4'hF; wd = r0; end
            PL1:  we = 4'hF;
            C1:   la = top;
            C2:   begin la = top; we = 4'b1000; wd[63:48] = {3'd0, q[60:48]}; end
            C4:   begin la = io; we = 4'hF; wd = {32'd0, BIG}; end
            default: ;
        endcase
    end

    always_ff @(posedge clk) begin
        if (r_we)
            case (r_a)
                4'd0: v <= r_d[9:0];
                4'd1: begin x0 <= r_d[11:0]; xr <= r_d[27:16]; end
                4'd2: spa <= r_d[27:3];
                4'd3: begin ib <= r_d[12:2]; iob <= r_d[28:18]; nsp <= '0; ebp <= 11'h7E0; end
                4'd4: begin st <= G1; busy <= 1'b1; end
                4'd5: begin st <= (t == top) ? T0 : I1; busy <= 1'b1; ev <= 1'b0; end
                4'd6: begin st <= F1; busy <= 1'b1; ev <= 1'b0; end
                default: ;
            endcase
        case (st)
            G1: begin
                pa <= ib; pn <= 11'(NEWL); io <= iob; lim <= iob + 11'(MAXA);
                pu <= '1; top <= BG; last <= x0; tk <= 16'h7FFF;
                st <= G2;
            end
            G2: st <= G3;
            G3: begin {sa, ua} <= q; st <= G4; end
            G4: begin {sn, un} <= q; st <= PICK; end
            // the next edge from the left; at the same place a new one first
            PICK: begin
                sel <= new1;
                {su, u} <= new1 ? {sn, un} : {sa, ua};
                if (new1) pn <= pn + 11'd2; else pa <= pa + 11'd2;
                st <= W1;
                if (new1 && (un == BIG)) begin iu <= xr; md <= LAST; st <= E0; end
            end
            W1: begin w2 <= q[31:0]; st <= SF; end
            SF: begin
                rec  <= q;
                u2   <= u + su;
                iu   <= u[31:20];
                gone <= (w2[30:16] <= {5'd0, v});
                full <= (io == lim);
                st   <= DO;
            end
            DO: begin
                if (sel) {sn, un} <= q; else {sa, ua} <= q;
                t  <= top;
                md <= lead ? INS : RM;
                st <= OUT;
                if (!lead && (nest == 3'd1)) st <= R1;
                if (lead && (nest == 3'd0)) st <= ($signed(key) < $signed(tk)) ? T0 : (key == tk) ? EQ : F1;
            end
            // into the next line's list, which stays sorted
            OUT: begin
                ow <= io;
                st <= OUT2;
                if (gone || full) st <= PICK;
                else if (($signed(u2) < $signed(pu)) && (io != iob)) begin t <= io; st <= SR1; end
                else pu <= u2;
            end
            OUT2: begin io <= io + 11'd2; st <= PICK; end
            SR1: st <= SR2;
            SR2: begin r0 <= q; st <= ($signed(u2) < $signed(q[31:0])) ? SR3 : PL1; end
            SR3: st <= SR4;
            SR4: begin t <= t - 11'd2; st <= (t - 11'd2 == iob) ? PL1 : SR1; end
            PL1: begin ow <= t; st <= OUT2; end
            // a surface ends
            R1: st <= R2;
            R2: begin rq <= {nest - 3'd1, rec[60:48]}; st <= (pv != BG) ? OUT : span ? SP3 : T1; end
            T1: begin last <= iu; top <= nx; st <= T2; end
            T2: begin tk <= q[47:32]; st <= OUT; end
            // a surface begins: before t
            T0:  st <= span ? SP2 : T0B;
            T0B: begin last <= iu; tk <= key; rpv <= BG; top <= s; st <= I1; end
            F1: st <= F2;
            F2: begin t <= q[12:2]; st <= F3; end
            F3: begin
                rpv <= q[28:18];
                if (f_lt) st <= I1;
                else if (f_eq) st <= EQ;
                else t <= q[12:2];
            end
            EQ: if (!r_we) begin ev <= 1'b1; busy <= 1'b0; end
            I1: st <= I2;
            I2: st <= I3;
            I3: st <= OUT;
            // the top surface's span from last to iu
            // (R2 knows the surface's word already)
            SP2: begin rq <= q[63:48]; st <= SP4; end
            SP3: st <= SP4;
            SP4: if (mw_rdy) begin
                nsp  <= nsp + 13'd1;
                ebp  <= {ebp[10:3], ebp[2:0] + 3'd1};
                last <= iu;
                st   <= (md == RM) ? T1 : (md == INS) ? T0B : C1;
            end
            // the end of the line: empty the list
            E0: st <= span ? SP2 : C1;
            C1: st <= (top == BG) ? C4 : C2;
            C2: begin top <= q[12:2]; st <= C1; end
            C4: begin
                ib <= iob; iob <= ib; v <= v + 10'd1;
                busy <= 1'b0;
                st <= IDLE;
            end
            default: ;
        endcase
        if (st == SP4 && mw_rdy) spa <= spa + 25'd1;
        if (reset) begin st <= IDLE; busy <= 1'b0; ev <= 1'b0; end
    end
endmodule
