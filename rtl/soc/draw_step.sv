// SPDX-License-Identifier: GPL-3.0-or-later
//
// Step engine of the drawing unit (doom_draw.sv): a small sequencer that walks a wall's columns
// (or anything else that is a short loop) and gives the unit its draw commands, so that the CPU
// sends one command per wall and not five per column. The game loads the program (sim/doom_draw/
// step/asm.py makes it) and the loop's constants through the unit's registers; loads and stores
// go to DDR3, stores also drop the line from the CPU's caches.
//
// 32 registers R (loop variables; both operands), 32 constants K (operand B). Instructions:
//   [31:27] op  [26:25] when: 0 always, 1 if G is set, 2 if F is clear, 3 if F is set  [24:20] D  [19:15] A
//   [14:13] B is: 0 R[12:8], 1 K[12:8], 2 result [10:8], 3 the signed number [12:0]
// Results: 0 M the last load; 1, 2, 3 P the last product's bits 31:0, 47:16, 63:32; 4 Q the last
// quotient. Reading one waits for it.
//   0 none         1 D = A + B       2 D = A - B      3 D = min(A, B)   4 D = max(A, B)
//   5 D = A and B  6 D = {B, A} 16 bits each          7 D = {B, A} 8 bits each
//   8 D = (A + B) >> 12              9 D = (A - B) >> 16               (all signed)
//  10 F = A < B (D = 1: G)   11 load [A + B], 12 store B at [A]: D = {stream, size}
//  13 P = A * B   14 the same, unsigned              15 Q = A / B unsigned
//  16 send A + B to the unit's register D            17 go to B, after the next two instructions
//  18 stop
// size: 0 byte, 1 signed 16 bits, 2 32 bits. Load streams: 8 buffers of 32 bytes. Store streams: the
// CPU drops a line from its caches once its stream goes to another line or everything is done.
// Store size 3: 16 bits, and the load stream of the same number forgets its buffer (for a table
// that the program itself writes and reads).
// D is ready for the instruction after the next one; F and G for the next one.
module draw_step (
    input  logic        clk,
    input  logic        reset,

    // registers and program, from the command queue (only while busy is low)
    input  logic        w_r, w_k, w_p, w_pa, w_go,
    input  logic [4:0]  w_n,
    input  logic [31:0] w_d,
    output logic        busy,

    // commands to the unit
    output logic        o_v,
    output logic [4:0]  o_r,
    output logic [31:0] o_d,
    input  logic        o_rdy,

    // DDR3: reads of 4 words, writes of one
    output logic        m_req,
    output logic        m_we,
    output logic [24:0] m_addr,
    output logic [31:0] m_wd,
    output logic [7:0]  m_be,
    input  logic        m_ack,
    input  logic        m_valid,
    input  logic [63:0] m_rd,

    // cache lines written (128 bytes)
    input  logic        idle,           // nothing more in the queue
    output logic        dirty,          // the CPU still has to be told of some
    output logic        snp_v,
    output logic [27:7] snp_a,
    input  logic        snp_rdy
);
  typedef enum logic [4:0] {
    NOP, ADD, SUB, MIN, MAX, AND, PK, PKB, SR12, SR16, CLT, LD, ST, MUL, MULU, DIV, OUT, BR, STOP
  } op_t;

  // ------------------------------------------------------------------ program
  logic [8:0]  pc, pa;
  logic        run, iv;
  logic [31:0] ir;
  logic        go_i, go_x;            // the instruction in the read / execute step moves on
  logic        br;
  logic [8:0]  br_a;
  logic        stop;
  draw_ram #(.AW(9), .BW(32), .BN(1)) pm (.clk, .we(w_p), .wa(pa), .wd(w_d), .re(go_i), .ra(pc), .q(ir));
  always_ff @(posedge clk) begin
    if (w_pa)     pa <= w_d[8:0];
    else if (w_p) pa <= pa + 9'd1;
    if (w_go) begin
      pc  <= w_d[8:0];
      run <= 1'b1;
    end else begin
      if (br && go_x) pc <= br_a;
      else if (go_i && run) pc <= pc + 9'd1;
      if (stop) run <= 1'b0;
    end
    if (stop)      iv <= 1'b0;
    else if (go_i) iv <= run;
    if (reset) begin run <= 1'b0; iv <= 1'b0; end
  end

  // ------------------------------------------------------------------ read step
  (* ramstyle = "MLAB, no_rw_check" *) logic [31:0] ra_m [0:31];
  (* ramstyle = "MLAB, no_rw_check" *) logic [31:0] rb_m [0:31];
  (* ramstyle = "MLAB, no_rw_check" *) logic [31:0] k_m  [0:31];
  logic        d_we;
  logic [4:0]  d_n;
  logic [31:0] d_d;
  always_ff @(posedge clk) begin
    if (d_we || w_r) begin
      ra_m[busy ? d_n : w_n] <= busy ? d_d : w_d;
      rb_m[busy ? d_n : w_n] <= busy ? d_d : w_d;
    end
    if (w_k) k_m[w_n] <= w_d;
  end
  logic [31:0] res_m, res_q;
  logic [63:0] res_p;
  logic [31:0] spc;
  always_comb
    case (ir[10:8])
      3'd0:    spc = res_m;
      3'd1:    spc = res_p[31:0];
      3'd2:    spc = res_p[47:16];
      3'd3:    spc = res_p[63:32];
      default: spc = res_q;
    endcase

  logic        xv;
  op_t         xop;
  logic [1:0]  xw;
  logic [4:0]  xd;
  logic [31:0] xa, xb;
  logic        m_pend, p_pend, q_pend;
  wire         xm = xv && (xop == LD);
  wire         xp = xv && (xop == MUL || xop == MULU);
  wire         xq = xv && (xop == DIV);
  wire         is_s = (ir[14:13] == 2'd2);
  wire         wait_s = is_s && ((ir[10:8] == 3'd0) ? (m_pend || xm) :
                                 (ir[10:8] == 3'd4) ? (q_pend || xq) : (p_pend || xp));
  assign       go_i = go_x && !(iv && wait_s);
  always_ff @(posedge clk) begin
    if (go_x) begin
      xv  <= iv && !wait_s && !stop;
      xop <= op_t'(ir[31:27]);
      xw  <= ir[26:25];
      xd  <= ir[24:20];
      xa  <= ra_m[ir[19:15]];
      case (ir[14:13])
        2'd0:    xb <= rb_m[ir[12:8]];
        2'd1:    xb <= k_m[ir[12:8]];
        2'd2:    xb <= spc;
        default: xb <= {{19{ir[12]}}, ir[12:0]};
      endcase
    end
    if (reset) xv <= 1'b0;
  end

  // ------------------------------------------------------------------ execute step
  logic        flag, flag_g;
  wire         xe  = xv && ((xw == 2'd0) || (xw[1] ? (xw[0] == flag) : flag_g));
  wire         sub = !(xop == ADD || xop == SR12 || xop == LD || xop == OUT);
  wire  [31:0] sum = xa + (xb ^ {32{sub}}) + 32'(sub);
  wire         lt  = (xa[31] != xb[31]) ? xa[31] : sum[31];
  logic        st_v;
  wire         x_wait = (xop == LD && m_pend) || (xop == ST && (st_v || (m_pend && xd[1:0] == 2'd3 && xd[4:2] == ls))) || (xop == OUT && o_v) ||
                        (xop == DIV && q_pend) || (xop == BR && iv && wait_s) || ((xop == MUL || xop == MULU) && p_pend);
  assign       go_x = !(xe && x_wait);
  wire         x_do = xe && !x_wait;
  assign       d_we = x_do && (xop >= ADD && xop <= SR16);
  assign       d_n  = xd;
  always_comb
    case (xop)
      MIN:     d_d = lt ? xa : xb;
      MAX:     d_d = lt ? xb : xa;
      AND:     d_d = xa & xb;
      PK:      d_d = {xb[15:0], xa[15:0]};
      PKB:     d_d = {16'd0, xb[7:0], xa[7:0]};
      SR12:    d_d = {{12{sum[31]}}, sum[31:12]};
      SR16:    d_d = {{16{sum[31]}}, sum[31:16]};
      default: d_d = sum;
    endcase
  assign       br   = x_do && (xop == BR);
  assign       br_a = xb[8:0];
  assign       stop = x_do && (xop == STOP);
  always_ff @(posedge clk) begin
    if (x_do && xop == CLT && !xd[0]) flag   <= lt;
    if (x_do && xop == CLT &&  xd[0]) flag_g <= lt;
    if (o_rdy) o_v <= 1'b0;
    if (x_do && xop == OUT) begin
      o_v <= 1'b1;
      o_r <= xd;
      o_d <= sum;
    end
    if (reset) o_v <= 1'b0;
  end

  // product: two registers
  logic signed [65:0] p1;
  logic        p1_v;
  always_ff @(posedge clk) begin
    p1    <= $signed({xa[31] && (xop == MUL), xa}) * $signed({xb[31] && (xop == MUL), xb});
    p1_v  <= x_do && (xop == MUL || xop == MULU);
    if (p1_v) res_p <= p1[63:0];
    if (x_do && (xop == MUL || xop == MULU)) p_pend <= 1'b1;
    else if (p1_v)                           p_pend <= 1'b0;
    if (reset) p_pend <= 1'b0;
  end

  // quotient: one bit per clock
  logic [31:0] dv, rem;
  logic [5:0]  dv_n;
  wire  [32:0] rs  = {rem, res_q[31]};
  wire  [33:0] rd  = {1'b0, rs} - {2'b00, dv};
  always_ff @(posedge clk) begin
    if (x_do && xop == DIV) begin
      dv     <= xb;
      rem    <= '0;
      res_q  <= xa;
      dv_n   <= 6'd31;
      q_pend <= 1'b1;
    end else if (q_pend) begin
      rem    <= rd[33] ? rs[31:0] : rd[31:0];
      res_q  <= {res_q[30:0], !rd[33]};
      dv_n   <= dv_n - 6'd1;
      if (dv_n == 6'd0) q_pend <= 1'b0;
    end
    if (reset) q_pend <= 1'b0;
  end

  // ------------------------------------------------------------------ loads and stores
  logic [27:0] la, sa;
  logic [2:0]  ls;
  logic [1:0]  lz;
  logic        lf, lr;                // line on its way; read requested
  logic [1:0]  ln;
  logic [7:0]  sb_v;
  (* ramstyle = "MLAB, no_rw_check" *) logic [22:0] sb_t [0:7];
  (* ramstyle = "MLAB, no_rw_check" *) logic [63:0] sb_m [0:31];
  wire  [63:0] sw  = sb_m[{ls, la[4:3]}];
  wire  [31:0] sw2 = la[2] ? sw[63:32] : sw[31:0];
  wire  [15:0] sw1 = la[1] ? sw2[31:16] : sw2[15:0];
  wire  [7:0]  sw0 = la[0] ? sw1[15:8] : sw1[7:0];
  wire         l_hit = sb_v[ls] && (sb_t[ls] == la[27:5]);
  always_ff @(posedge clk) begin
    if (x_do && xop == LD) begin
      m_pend <= 1'b1;
      la     <= sum[27:0];
      ls     <= xd[4:2];
      lz     <= xd[1:0];
    end else if (m_pend && !lf && l_hit) m_pend <= 1'b0;
    if (!lf)
      case (lz)
        2'd0:    res_m <= {24'd0, sw0};
        2'd1:    res_m <= {{16{sw1[15]}}, sw1};
        default: res_m <= sw2;
      endcase
    if (m_pend && !lf && !l_hit) begin
      lf       <= 1'b1;
      lr       <= 1'b1;
      ln       <= 2'd0;
      sb_v[ls] <= 1'b0;
    end
    if (m_ack && !m_we) lr <= 1'b0;
    if (lf && m_valid) begin
      ln <= ln + 2'd1;
      if (ln == 2'd3) begin
        lf       <= 1'b0;
        sb_v[ls] <= 1'b1;
      end
    end
    if (x_do && xop == ST && xd[1:0] == 2'd3) sb_v[xd[4:2]] <= 1'b0;
    if (w_go) sb_v <= '0;
    if (reset) begin m_pend <= 1'b0; lf <= 1'b0; lr <= 1'b0; end
  end
  always_ff @(posedge clk) begin
    if (lf && m_valid) sb_m[{ls, ln}] <= m_rd;
    if (lf)            sb_t[ls] <= la[27:5];
  end

  // one store waits here; dl: the line each stream writes to
  logic [2:0]  ss, fi;
  logic [7:0]  dl_v;
  (* ramstyle = "MLAB, no_rw_check" *) logic [20:0] dl_m [0:7];
  wire  [2:0]  di   = busy ? ss : fi;
  wire  [20:0] dl_q = dl_m[di];
  wire         dl_h = dl_v[di] && (dl_q == sa[27:7]);
  wire         st_n = st_v && !dl_h;                                // to another line
  wire         st_go = st_v && !(m_ack && m_we) && dl_h;
  wire         dl_o = dl_v[di] && !snp_v && (busy ? st_n : idle);   // done with this one
  assign       dirty = snp_v || (dl_v != 8'd0);
  always_ff @(posedge clk) begin
    if (x_do && xop == ST) begin
      st_v <= 1'b1;
      sa   <= xa[27:0];
      ss   <= xd[4:2];
      m_wd <= (xd[1:0] == 2'd0) ? {4{xb[7:0]}} : xd[0] ? {2{xb[15:0]}} : xb;
      m_be <= ((xd[1:0] == 2'd0) ? 8'h01 : xd[0] ? 8'h03 : 8'h0F) << xa[2:0];
    end else if (m_ack && m_we) st_v <= 1'b0;
    if (snp_rdy) snp_v <= 1'b0;
    if (dl_o) begin
      snp_v    <= 1'b1;
      snp_a    <= dl_q;
      dl_v[di] <= 1'b0;
    end else if (busy && st_n && !dl_v[ss]) dl_v[ss] <= 1'b1;
    if (!busy) fi <= fi + 3'(!dl_v[fi]);
    // (a request stays as it is until it is taken)
    if (!m_req || m_ack) begin
      m_req <= st_go || (lr && !st_v && !(m_ack && !m_we));
      m_we  <= st_go;
    end
    if (reset) begin st_v <= 1'b0; snp_v <= 1'b0; m_req <= 1'b0; dl_v <= '0; end
  end
  always_ff @(posedge clk) if (st_n && !dl_v[ss]) dl_m[ss] <= sa[27:7];
  assign m_addr = m_we ? sa[27:3] : {la[27:5], 2'b00};

  always_ff @(posedge clk)
    if (reset)     busy <= 1'b0;
    else if (w_go) busy <= 1'b1;
    else if (!run && !iv && !xv && !o_v && !st_v && !lf) busy <= 1'b0;
endmodule

// One M10K: BN bytes of BW bits, a write port with byte enables and a read port that keeps its
// data while re is low. Written out for Quartus, which builds registers when re depends on q.
module draw_ram #(parameter int AW = 8, BW = 9, BN = 4) (
    input  logic                clk,
    input  logic [BN-1:0]       we,
    input  logic [AW-1:0]       wa,
    input  logic [BN*BW-1:0]    wd,
    input  logic                re,
    input  logic [AW-1:0]       ra,
    output logic [BN*BW-1:0]    q
);
`ifdef ALTERA_RESERVED_QIS
  altsyncram #(
      .operation_mode("DUAL_PORT"), .ram_block_type("M10K"), .intended_device_family("Cyclone V"),
      .width_a(BN * BW), .widthad_a(AW), .numwords_a(1 << AW), .width_byteena_a(BN), .byte_size(BN > 1 ? BW : 8),
      .width_b(BN * BW), .widthad_b(AW), .numwords_b(1 << AW), .width_byteena_b(1),
      .address_reg_b("CLOCK0"), .rdcontrol_reg_b("CLOCK0"), .outdata_reg_b("UNREGISTERED"),
      .read_during_write_mode_mixed_ports("DONT_CARE"), .power_up_uninitialized("FALSE")
  ) ram (
      .clock0(clk), .wren_a(|we), .address_a(wa), .data_a(wd), .byteena_a(BN > 1 ? we : {BN{1'b1}}),
      .rden_b(re), .address_b(ra), .q_b(q),
      .aclr0(1'b0), .aclr1(1'b0), .addressstall_a(1'b0), .addressstall_b(1'b0), .byteena_b(1'b1), .clock1(1'b1),
      .clocken0(1'b1), .clocken1(1'b1), .clocken2(1'b1), .clocken3(1'b1), .data_b({(BN * BW){1'b1}}), .eccstatus(),
      .q_a(), .rden_a(1'b1), .wren_b(1'b0));
`else
  logic [BN-1:0][BW-1:0] mem [0:(1<<AW)-1];
  initial for (int i = 0; i < (1 << AW); i++) mem[i] = '0;
  always_ff @(posedge clk) begin
    for (int b = 0; b < BN; b++) if (we[b]) mem[wa][b] <= wd[b*BW +: BW];
    if (re) q <= mem[ra];
  end
`endif
endmodule
