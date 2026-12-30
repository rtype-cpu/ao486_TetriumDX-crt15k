// SPDX-License-Identifier: GPL-3.0-or-later
//
// Doom drawing unit (experimental): draws textured wall / sprite columns and floor / ceiling
// spans into the planar VGA memory (mode Y) while the CPU goes on. A game has to be patched
// to use it; it does nothing until it is switched on through its I/O port.
//
// I/O port D0D0h: read 5Ah = present and idle, 5Bh = busy; write bit 0 = enable.
//
// Registers: 32-bit writes to physical CD000h + 4 * n (uncached, dropped by ram_direct), queued:
//   0 draw a column: x [8:0], first line [23:16], last line [31:24]
//   1 texture address (column or 64 x 64 flat)
//   2 column: texture step per line (16.16)      3 column: texture position at the view's middle line
//   4 colour map address (in the 32 maps loaded by register 10)
//   5 span: position (Y:X, 6.10 each)            6 span: step
//   7 draw a span: x1 [8:0], line [16:9], x2 [25:17]
//   8 view origin in a VGA plane [15:0]          9 view's middle line
//  10 load 32 colour maps from this address     11 drop the cached textures
// Build engine (Duke Nukem 3D), chained 320 x 200 pages:
//  16 texture size and page: log2 of the width [3:0] and height [7:4] (up to 8), VGA page [9:8]
//   5, 6 V position and step, 17, 18 U position and step (0.32 of the texture each)
//  19 draw a run: first pixel's offset in the page [15:0], pixels - 1 [24:16], colour map [29:25],
//     downwards [30], colour 255 is transparent [31]. Textures are stored by columns (U:V).
// Sloped floors: a column drawn upwards, perspective every 8 pixels (slopevlin in Duke's A.ASM):
//  20 shade list entry: number [8:0], colour map [20:16]      24 z step per 8 pixels
//  21 U factor [31:10], shade list entry of the lowest pixel [8:0]      22 V factor [31:10]
//  23 z at the lowest pixel     17, 5 U and V origin
//  25 draw: lowest pixel's offset in the page [15:0], pixels - 1 [23:16]
// Step engine (draw_step.sv), which walks a whole wall and writes the registers above itself:
//  26 start at this program word                 27 program word (goes to the next one)
//  28 address for 27                             29 colour map by its number (in place of 4)
//  32-63 its registers R, 64-95 its constants K
//  30 columns: colour map number [31:27] and step [22:0] (29 and 2 in one)
//
// Clocks: clk is the CPU / DDR3 clock, the VGA memory runs on clk / 2; sys_ce is high in the
// clk cycles that end with a VGA clock edge. A column takes one VGA clock per pixel, a span
// one per four pixels plus what the pipeline needs (one pixel per clk).
module doom_draw #(parameter int CW = 9) (   // log2 of the command buffer after the step engine
    input  logic        clk,
    input  logic        sys_ce,
    input  logic        reset,

    // CPU writes as ram_direct takes them
    input  logic        en,
    input  logic        cpu_we,
    input  logic [28:0] cpu_addr,       // 64-bit words
    input  logic [7:0]  cpu_be,
    input  logic [63:0] cpu_data,
    output logic        hold,           // queue nearly full: take nothing more from the CPU
    output logic        busy,
    output logic        busy_cmd,       // commands left, or the step engine at work: only drawing may go on

    // DDR3 reads, always 16 words
    output logic        rd_req,
    output logic [24:0] rd_addr,
    input  logic        rd_ack,
    input  logic        rd_valid,
    input  logic [63:0] rd_data,

    // step engine: DDR3 reads of 4 words, writes of one, and the cache lines it wrote
    output logic        st_req,
    output logic        st_we,
    output logic [24:0] st_addr,
    output logic [31:0] st_wdata,
    output logic [7:0]  st_be,
    input  logic        st_ack,
    input  logic        st_valid,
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
  localparam logic [28:0] WIN = 29'(32'h000C_D000 >> 3);

  // ------------------------------------------------------------------ command queue
  logic        s_v, s_hi;
  logic [28:0] s_a;
  logic [63:0] s_d;
  always_ff @(posedge clk) begin
    s_v  <= en && cpu_we && !reset;
    s_a  <= cpu_addr;
    s_hi <= (cpu_be[3:0] == 4'd0);
    s_d  <= cpu_data;
  end
  wire         q_push = s_v && (s_a[28:6] == WIN[28:6]);

  (* ramstyle = "M10K, no_rw_check" *) logic [38:0] q_mem [0:255];
  logic [7:0]  q_wp, q_rp;
  logic [38:0] q_out;
  logic        q_v;
  wire         q_pop;
  wire  [7:0]  q_rn = q_rp + 8'(q_pop);
  wire  [7:0]  q_n  = q_wp - q_rp;
  always_ff @(posedge clk) begin
    if (q_push) q_mem[q_wp] <= {s_a[5:0], s_hi, s_hi ? s_d[63:32] : s_d[31:0]};
    q_out <= q_mem[q_rn];
    if (reset) begin
      q_wp <= '0; q_rp <= '0; q_v <= 1'b0; hold <= 1'b0;
    end else begin
      if (q_push) q_wp <= q_wp + 8'd1;
      q_rp <= q_rn;
      q_v  <= (q_rn != q_wp);
      hold <= (q_n >= 8'd240);
    end
  end
  // Commands for the unit go on through a second buffer: from the queue or, while the step engine
  // runs, from the engine, which can so be some columns ahead of the drawing.
  logic        e_busy, e_dirty, e_v;
  logic [4:0]  e_r;
  logic [31:0] e_d;
  logic        b_full;
  wire         q_e    = (q_out[38:37] != 2'd0) || (q_out[36:32] >= 5'd26 && q_out[36:32] <= 5'd28);   // for the engine
  wire         e_pop  = q_pop && q_e;
  assign       q_pop  = q_v && !e_busy && (q_e || !b_full);
  draw_step step (
      .clk, .reset,
      .w_r(e_pop && q_out[38:37] == 2'd1), .w_k(e_pop && q_out[38:37] == 2'd2),
      .w_p(e_pop && q_out[38:32] == 7'd27), .w_pa(e_pop && q_out[38:32] == 7'd28), .w_go(e_pop && q_out[38:32] == 7'd26),
      .w_n(q_out[36:32]), .w_d(q_out[31:0]), .busy(e_busy),
      .o_v(e_v), .o_r(e_r), .o_d(e_d), .o_rdy(!b_full),
      .m_req(st_req), .m_we(st_we), .m_addr(st_addr), .m_wd(st_wdata), .m_be(st_be),
      .m_ack(st_ack), .m_valid(st_valid), .m_rd(rd_data),
      .idle(!s_v && !q_push && !q_v && q_n == 8'd0), .dirty(e_dirty), .snp_v, .snp_a, .snp_rdy);

  (* ramstyle = "M10K, no_rw_check" *) logic [36:0] b_mem [0:(1<<CW)-1];
  logic [CW-1:0] b_wp, b_rp;
  logic [36:0] b_in, b_out;
  logic        b_we, c_v;
  wire         c_pop;
  wire [CW-1:0] b_rn = b_rp + CW'(c_pop);
  wire [CW-1:0] b_n  = b_wp - b_rp;
  always_ff @(posedge clk) begin
    b_we <= (e_v && !b_full) || (q_pop && !q_e);
    b_in <= e_busy ? {e_r, e_d} : q_out[36:0];
    if (b_we) b_mem[b_wp] <= b_in;
    b_out <= b_mem[b_rn];
    b_full <= (b_n >= CW'((1 << CW) - 8));
    if (reset) begin
      b_wp <= '0; b_rp <= '0; c_v <= 1'b0; b_we <= 1'b0;
    end else begin
      if (b_we) b_wp <= b_wp + 1'b1;
      b_rp <= b_rn;
      c_v  <= (b_rn != b_wp);
    end
  end
  wire  [4:0]  c_r = b_out[36:32];
  wire  [31:0] c_d = b_out[31:0];

  // ------------------------------------------------------------------ registers, front end
  logic [27:0] r_src;
  logic [22:0] r_iscale, r_texmid;
  logic [23:0] r_cmbase;
  logic [4:0]  r_cmap;
  logic [31:0] r_frac, r_step;
  logic [15:0] r_base;
  logic [8:0]  r_centery;
  logic [31:0] r_u, r_du;
  logic [3:0]  r_xb, r_yb;
  logic [1:0]  r_page;
  logic [21:0] r_gx, r_gy;
  logic [31:0] r_z, r_dz;
  logic [8:0]  r_si;

  typedef enum logic [3:0] {F_IDLE, F_SET1, F_SET2, F_SETD, F_RUN, F_CMAP, F_CMAPW, F_SLP, F_SLA} f_t;
  f_t          fs;
  logic        w_col, w_dk, w_mask;
  logic [31:0] w_u, w_du;
  logic [3:0]  w_xs, w_ys;            // 8 - log2 of the size
  logic [1:0]  w_page;
  logic [27:0] w_src;
  logic [4:0]  w_cmap;
  logic [31:0] w_frac, w_step;        // columns: [22:0]
  logic [15:0] w_dst;
  logic [1:0]  w_lane;
  logic [8:0]  w_n;                   // pixels left - 1
  logic signed [9:0]  w_dy;
  logic signed [32:0] w_prod;
  logic [7:0]  w_y;                   // the row, counts on
  logic [15:0] w_tag;                 // columns: address of row 0 (Build: / 4)
  wire  [7:0]  w_row5 = 8'((18'(w_dst[13:4]) * 18'd205) >> 10);   // Build: w_dst / 80
  logic [6:0]  w_xb;
  logic        w_sl, w_sl0;           // sloped floor; its first reciprocal is still to come
  logic [4:0]  w_more;                // pieces of 8 pixels after this one
  logic [2:0]  w_n8;                  // pixels - 1 in the last piece
  logic [8:0]  w_si;

  wire         adv;                   // the pipeline takes the front end's pixel
  wire         p_empty, p0_free;
  wire         is_go   = (c_r == 5'd0) || (c_r == 5'd7) || (c_r == 5'd19) || (c_r == 5'd20) || (c_r == 5'd25);
  wire         is_sync = (c_r == 5'd10) || (c_r == 5'd11);
  assign       c_pop = c_v && ((fs == F_IDLE) ? ((!is_sync || p_empty) && (!is_go || p0_free))
                                              : (fs == F_RUN && !w_sl && !is_go && !is_sync));
  wire         go_col  = c_pop && (c_r == 5'd0) && (c_d[23:16] <= c_d[31:24]);
  wire         go_span = c_pop && (c_r == 5'd7) && (c_d[8:0] <= c_d[25:17]);
  wire         go_dk   = c_pop && (c_r == 5'd19);
  wire         go_sl   = c_pop && (c_r == 5'd25);
  wire         inval   = c_pop && (c_r == 5'd11);
  wire         f_last  = (w_n == 9'd0);
  logic [5:0]  cm_n;                  // colour map load: line number
  wire         fl_done;

  // ------------------------------------------------------------------ sloped floors: factor * 2^33 / z
  // The reciprocal is taken as the game does it: z cut to 12 significant bits, result cut to an
  // integer. Its bits come highest first, so each one goes straight into the two products.
  typedef enum logic [2:0] {D_IDLE, D_ABS, D_NORM, D_SIGN, D_DIV} d_t;
  d_t          ds;
  logic        d_neg;
  logic [31:0] d_z;
  logic [5:0]  d_n;                   // result bits left - 1
  logic [12:0] d_r;
  logic [31:0] d_u, d_v, o_u, o_v;
  wire         d_go;
  wire  [13:0] d_t1 = {1'b0, d_r} - {2'b00, d_z[31:20]};
  wire         d_q  = !d_t1[13];
  wire         d_b  = (ds == D_SIGN) || (d_q ^ d_neg);
  wire         d_s  = (ds == D_SIGN);
  wire  [31:0] d_gx = {{10{r_gx[21]}}, r_gx}, d_gy = {{10{r_gy[21]}}, r_gy};
  always_ff @(posedge clk) begin
    case (ds)
      D_IDLE: if (d_go) begin
        ds    <= D_ABS;
        d_neg <= r_z[31];
        d_z   <= r_z;
      end
      D_ABS: begin
        ds  <= D_NORM;
        d_z <= (d_z ^ {32{d_neg}}) + 32'(d_neg);
        d_n <= 6'd2;                  // 33 - 31
        d_u <= '0; d_v <= '0;
        d_r <= 13'd2048;
      end
      D_NORM:
        if (d_z[31] || d_n > 6'd32) ds <= d_neg ? D_SIGN : D_DIV;
        else if (d_z[31:28] == 4'd0) begin d_z <= d_z << 4; d_n <= d_n + 6'd4; end
        else begin d_z <= d_z << 1; d_n <= d_n + 6'd1; end
      D_SIGN: ds <= D_DIV;
      D_DIV: begin
        d_n <= d_n - 6'd1;
        d_r <= {d_q ? d_t1[11:0] : d_r[11:0], 1'b0};
        if (d_n == 6'd0) ds <= D_IDLE;
      end
      default: ds <= D_IDLE;
    endcase
    if (ds == D_SIGN || ds == D_DIV) begin
      d_u <= {d_u[30:0], 1'b0} + ((d_gx & {32{d_b}}) ^ {32{d_s}}) + 32'(d_s);
      d_v <= {d_v[30:0], 1'b0} + ((d_gy & {32{d_b}}) ^ {32{d_s}}) + 32'(d_s);
    end
    if (reset) ds <= D_IDLE;
  end
  // the front end takes a finished reciprocal and starts the next one
  wire         sl_ok = (fs == F_SLP) && (ds == D_IDLE);
  assign       d_go  = (go_sl_q || (sl_ok && (w_sl0 || w_more != 5'd0)));
  logic        go_sl_q;
  always_ff @(posedge clk) go_sl_q <= go_sl && !reset;

  (* ramstyle = "M10K, no_rw_check" *) logic [4:0] sh_mem [0:511];
  logic [4:0]  sh_q;                  // read as the pixel goes from P0 to P1
  logic [8:0]  p0_si;
  wire         p0_go;
  always_ff @(posedge clk) begin
    if (c_pop && c_r == 5'd20) sh_mem[c_d[8:0]] <= c_d[20:16];
    if (p0_go) sh_q <= sh_mem[p0_si];
  end

  always_ff @(posedge clk) begin
    if (d_go) r_z <= r_z + r_dz;
    if (c_pop)
      case (c_r)
        5'd21: {r_gx, r_si} <= {c_d[31:10], c_d[8:0]};
        5'd22: r_gy      <= c_d[31:10];
        5'd23: r_z       <= c_d;
        5'd24: r_dz      <= c_d;
        5'd1:  r_src     <= c_d[27:0];
        5'd2:  r_iscale  <= c_d[22:0];
        5'd3:  r_texmid  <= c_d[22:0];
        5'd4:  r_cmap    <= c_d[12:8] - r_cmbase[4:0];
        5'd29: r_cmap    <= c_d[4:0];
        5'd30: {r_cmap, r_iscale} <= {c_d[31:27], c_d[22:0]};
        5'd5:  r_frac    <= c_d;
        5'd6:  r_step    <= c_d;
        5'd8:  r_base    <= c_d[15:0];
        5'd9:  r_centery <= c_d[8:0];
        5'd16: {r_page, r_yb, r_xb} <= c_d[9:0];
        5'd17: r_u       <= c_d;
        5'd18: r_du      <= c_d;
        5'd10: r_cmbase  <= c_d[31:8];
        default: ;
      endcase

    case (fs)
      F_IDLE:
        if (go_sl) begin
          fs     <= F_SETD;
          w_sl   <= 1'b1;
          w_sl0  <= 1'b1;
          w_si   <= r_si;
          w_col  <= 1'b1;
          w_dk   <= 1'b1;
          w_mask <= 1'b0;
          w_src  <= r_src;
          w_frac <= r_frac;
          w_u    <= r_u;
          w_xs   <= 4'd8 - r_xb;
          w_ys   <= 4'd8 - r_yb;
          w_page <= r_page;
          w_lane <= c_d[1:0];
          w_dst  <= {2'b00, c_d[15:2]};
          w_more <= c_d[23:19];
          w_n8   <= c_d[18:16];
        end else if (go_dk) begin
          fs     <= c_d[30] ? F_SETD : F_RUN;
          w_col  <= c_d[30];
          w_dk   <= 1'b1;
          w_mask <= c_d[31];
          w_src  <= r_src;
          w_cmap <= c_d[29:25];
          w_frac <= r_frac;
          w_step <= r_step;
          w_u    <= r_u;
          w_du   <= r_du;
          w_xs   <= 4'd8 - r_xb;
          w_ys   <= 4'd8 - r_yb;
          w_page <= r_page;
          w_lane <= c_d[1:0];
          w_dst  <= {2'b00, c_d[15:2]};
          w_n    <= c_d[24:16];
        end else if (go_col || go_span) begin
          w_dk   <= 1'b0;
          w_mask <= 1'b0;
          fs     <= F_SET1;
          w_col  <= go_col;
          w_src  <= r_src;
          w_cmap <= r_cmap;
          w_frac <= r_frac;
          w_step <= go_col ? {9'd0, r_iscale} : r_step;
          w_lane <= c_d[1:0];
          w_xb   <= c_d[8:2];
          w_y    <= go_col ? c_d[23:16] : c_d[16:9];
          w_n    <= go_col ? {1'b0, c_d[31:24]} - {1'b0, c_d[23:16]} : c_d[25:17] - c_d[8:0];
          w_dy   <= $signed({2'b00, c_d[23:16]}) - $signed({1'b0, r_centery});
        end else if (c_pop && c_r == 5'd10) begin
          fs   <= F_CMAP;
          cm_n <= '0;
        end
      F_SET1: begin
        w_prod <= 33'(w_dy * $signed({1'b0, w_step[22:0]}));
        w_dst  <= r_base + {9'd0, w_xb};
        w_tag  <= r_base + {9'd0, w_xb};
        fs     <= F_SET2;
      end
      F_SET2: begin
        if (w_col) w_frac <= {9'd0, 23'(w_prod[22:0] + r_texmid)};
        w_dst <= w_dst + {2'b00, w_y, 6'd0} + {4'b0000, w_y, 4'd0};
        fs    <= F_RUN;
      end
      F_SLP:                            // (after go_sl, one clock for the start)
        if (sl_ok && !go_sl_q) begin
          o_u   <= d_u;
          o_v   <= d_v;
          w_sl0 <= 1'b0;
          if (w_sl0) begin
            w_du   <= {d_u[28:0], 3'd0};
            w_step <= {d_v[28:0], 3'd0};
            fs     <= F_SLA;
          end else begin
            w_du   <= d_u - o_u;
            w_step <= d_v - o_v;
            w_n    <= {6'd0, (w_more == 5'd0) ? w_n8 : 3'd7};
            w_more <= w_more - 5'd1;
            fs     <= F_RUN;
          end
        end
      F_SLA: begin                      // position at the lowest pixel
        w_u    <= w_u + w_du;
        w_frac <= w_frac + w_step;
        fs     <= F_SLP;
      end
      F_SETD: begin
        w_y   <= w_row5;
        w_tag <= w_dst - {2'b00, w_row5, 6'd0} - {4'b0000, w_row5, 4'd0};
        fs    <= w_sl ? F_SLP : F_RUN;
      end
      F_RUN:
        if (adv) begin
          w_frac <= w_frac + w_step;
          w_u    <= w_u + w_du;
          w_n    <= w_n - 9'd1;
          w_si   <= w_si - 9'd1;
          w_y    <= w_sl ? w_y - 8'd1 : w_y + 8'd1;
          if (w_col) w_dst <= w_dst + (w_sl ? -16'd80 : 16'd80);
          else begin
            w_lane <= w_lane + 2'd1;
            if (w_lane == 2'd3) w_dst <= w_dst + 16'd1;
          end
          if (f_last) begin
            if (w_sl && w_more != 5'h1F) fs <= F_SLP;
            else begin fs <= F_IDLE; w_sl <= 1'b0; end
          end
        end
      F_CMAP: fs <= F_CMAPW;
      F_CMAPW:
        if (fl_done) begin
          cm_n <= cm_n + 6'd1;
          fs   <= (cm_n == 6'd63) ? F_IDLE : F_CMAP;
        end
      default: fs <= F_IDLE;
    endcase
    if (reset) begin fs <= F_IDLE; w_sl <= 1'b0; end
  end

  // texel offset: a column's 7 bits, a flat's {y, x}
  // (Build: U and V cut to the texture's size, V in the low bits)
  wire  [7:0]  f_v   = w_frac[31:24] >> w_ys;
  wire  [7:0]  f_u   = w_u[31:24] >> w_xs;
  wire  [15:0] f_idx = w_dk  ? (({f_u, 8'd0} >> w_ys) | {8'd0, f_v}) :
                       w_col ? {9'd0, w_frac[22:16]} : {4'd0, w_frac[15:10], w_frac[31:26]};

  // ------------------------------------------------------------------ pipeline
  // P0 offset in the texture; P1 texture address: tag check, a miss holds P1 until the line is in; P2 texture data;
  // P3 colour map data; then the four planes' bytes are put together for one write
  typedef struct packed {
    logic [4:0]  cmap;
    logic [15:0] dst;
    logic [1:0]  lane;
    logic        emit;
    logic        mask;
    logic        sl;
    logic        col;                 // goes to the column joiner:
    logic [7:0]  row;
    logic [16:0] tag;
  } px_t;
  logic        p0_v, p1_v, p2_v, p3_v, p3_skip;
  logic [15:0] p0_i;
  logic [27:0] p1_a;
  logic [2:0]  p2_b, p3_b;
  px_t         p0, p1, p2, p3;
  logic [63:0] tx_q, cm_q;

  // texture cache: 4 KB, 32 lines of 128 bytes, direct mapped (a flat fits exactly)
  logic [31:0] t_v;
  (* ramstyle = "MLAB, no_rw_check" *) logic [15:0] t_tag [0:31];
  wire  [15:0] t_q  = t_tag[p1_a[11:7]];
  wire         hit  = t_v[p1_a[11:7]] && (t_q == p1_a[27:12]);
  wire         ce;                    // P2, P3 and the output step
  wire         p1_go = p1_v && hit && ce;
  assign       p0_go = p0_v && (!p1_v || p1_go);
  assign       p0_free = !p0_v || p0_go;
  assign       adv   = (fs == F_RUN) && p0_free;
  assign       p_empty = !(p0_v || p1_v || p2_v || p3_v);

  always_ff @(posedge clk) begin
    if (adv) begin
      p0_i    <= f_idx;
      p0.cmap <= w_cmap;
      p0.sl   <= w_sl;
      p0_si   <= w_si;
      p0.dst  <= w_dk ? {w_dst[13:0], w_page} : w_dst;
      p0.lane <= w_lane;
      p0.emit <= w_col || f_last || (w_lane == 2'd3);
      p0.mask <= w_mask;
      p0.col  <= w_col;
      p0.row  <= w_y;
      p0.tag  <= w_dk ? {1'b1, w_tag[13:0], w_page} : {1'b0, w_tag};
    end
    if (adv)        p0_v <= 1'b1;
    else if (p0_go) p0_v <= 1'b0;
    if (p0_go) begin                  // (w_src changes only once P0 is free)
      p1_a <= w_src + {12'd0, p0_i};
      p1   <= p0;
    end
    if (p0_go)      p1_v <= 1'b1;
    else if (p1_go) p1_v <= 1'b0;
    if (ce) begin
      p2_v <= p1_v && hit;
      p2   <= p1;
      if (p1.sl) p2.cmap <= sh_q;
      p2_b <= p1_a[2:0];
      p3_v <= p2_v;
      p3   <= p2;
      p3_b <= tx_q[{p2_b, 3'b000} +: 3];
      p3_skip <= p2.mask && (tx_q[{p2_b, 3'b000} +: 8] == 8'hFF);
    end
    if (reset) begin p0_v <= 1'b0; p1_v <= 1'b0; p2_v <= 1'b0; p3_v <= 1'b0; end
  end

  // ------------------------------------------------------------------ line fetch (textures, colour maps)
  logic        fl_act, fl_cm;
  logic [3:0]  fl_n;
  logic [4:0]  fl_ix;
  logic [15:0] fl_tag;
  wire         fl_miss = p1_v && !hit && !fl_act;
  wire         fl_cmgo = (fs == F_CMAP);
  assign       fl_done = fl_act && rd_valid && (fl_n == 4'd15);
  always_ff @(posedge clk) begin
    if (rd_ack) rd_req <= 1'b0;
    if (!fl_act) begin
      if (fl_cmgo || fl_miss) begin
        fl_act  <= 1'b1;
        fl_cm   <= fl_cmgo;
        fl_n    <= '0;
        rd_req  <= 1'b1;
        rd_addr <= fl_cmgo ? {r_cmbase[19:0], 5'd0} + {15'd0, cm_n, 4'd0} : {p1_a[27:7], 4'd0};
        fl_ix   <= p1_a[11:7];
        fl_tag  <= p1_a[27:12];
        if (!fl_cmgo) t_v[p1_a[11:7]] <= 1'b0;
      end
    end else if (rd_valid) begin
      fl_n <= fl_n + 4'd1;
      if (fl_n == 4'd15) begin
        fl_act <= 1'b0;
        if (!fl_cm) t_v[fl_ix] <= 1'b1;
      end
    end
    if (inval) t_v <= '0;
    if (reset) begin rd_req <= 1'b0; fl_act <= 1'b0; t_v <= '0; end
  end
  always_ff @(posedge clk) if (fl_done && !fl_cm) t_tag[fl_ix] <= fl_tag;

  (* ramstyle = "M10K, no_rw_check" *) logic [63:0] tx_mem [0:511];
  always_ff @(posedge clk) begin
    if (fl_act && !fl_cm && rd_valid) tx_mem[{fl_ix, fl_n}] <= rd_data;
    if (ce) tx_q <= tx_mem[p1_a[11:3]];
  end
  (* ramstyle = "M10K, no_rw_check" *) logic [63:0] cm_mem [0:1023];
  wire  [7:0]  texel = tx_q[{p2_b, 3'b000} +: 8];
  always_ff @(posedge clk) begin
    if (fl_act && fl_cm && rd_valid) cm_mem[{cm_n, fl_n}] <= rd_data;
    if (ce) cm_q <= cm_mem[{p2.cmap, texel[7:3]}];
  end

  // ------------------------------------------------------------------ column joiner
  // The VGA memory takes a write every second clock, a byte per plane. So up to four neighbouring
  // columns (one VGA address per row) are first put together here, a pixel per clock; then the
  // rows are written while the next columns go to the other bank.
  logic        j_f, j_fe;             // bank being filled; something in it
  logic [16:0] j_tag;
  logic [15:0] j_a;                   // its first row's address
  logic [7:0]  j_lo, j_hi;            // rows used
  logic        p3_diff;               // p3 is a column of another address than the bank
  logic        jw_v, jw_f;            // write step
  logic [7:0]  jw_row, jw_d;
  logic [3:0]  jw_m;
  logic        k_dk;
  logic        k_act, k_qv;           // the other bank: rows left to read, a row read
  logic [7:0]  k_row, k_hi, k_qrow;
  logic [15:0] k_a, k_qa;
  logic [7:0]  j_clr;                 // reset: empty both
  logic [3:0][8:0] j0_q, j1_q;
  wire  [3:0][8:0] k_q = j_f ? j0_q : j1_q;
  wire  [3:0]  k_m    = {k_q[3][8], k_q[2][8], k_q[1][8], k_q[0][8]};
  wire         o_ok   = !vga_we || (sys_ce && vga_ready);
  wire         k_done = k_qv && ((k_m == 4'd0) || o_ok);
  wire         k_step = !k_qv || k_done;
  wire         k_busy = k_act || k_qv;
  wire         j_col  = p3_v && p3.col;
  wire         j_acc  = j_col && (!j_fe || !p3_diff);
  wire         j_swap = j_fe && !k_busy && !jw_v && (p3_v ? (p3.col ? p3_diff : p3.emit) : (p_empty && fs == F_IDLE && !c_v));
  always_ff @(posedge clk) begin
    if (ce) p3_diff <= (p2.tag != (j_col ? p3.tag : j_tag));
    jw_v   <= j_acc;
    jw_f   <= j_f;
    jw_row <= p3.row;
    jw_d   <= pix;
    jw_m   <= p3_skip ? 4'd0 : (4'd1 << p3.lane);
    if (j_acc) begin
      j_fe  <= 1'b1;
      j_tag <= p3.tag;
      if (!j_fe || p3.row < j_lo) begin j_lo <= p3.row; j_a <= p3.dst; end
      if (!j_fe || p3.row > j_hi) j_hi <= p3.row;
    end
    if (k_step) begin
      k_qv   <= k_act;
      k_qrow <= k_row;
      k_qa   <= k_a;
      k_row  <= k_row + 8'd1;
      k_a    <= k_a + (k_dk ? 16'd320 : 16'd80);
      if (k_row == k_hi) k_act <= 1'b0;
    end
    if (j_swap) begin
      j_f   <= !j_f;
      j_fe  <= 1'b0;
      k_act <= 1'b1;
      k_row <= j_lo;
      k_hi  <= j_hi;
      k_a   <= j_a;
      k_dk  <= j_tag[16];
    end
    j_clr <= j_clr + 8'd1;
    if (reset) begin j_f <= 1'b0; j_fe <= 1'b0; jw_v <= 1'b0; k_act <= 1'b0; k_qv <= 1'b0; end
  end
  // a bank is written by the columns, or cleared behind the read
  wire         w0 = jw_v && !jw_f, w1 = jw_v && jw_f;
  wire  [7:0]  a0 = reset ? j_clr : w0 ? jw_row : k_qrow;
  wire  [7:0]  a1 = reset ? j_clr : w1 ? jw_row : k_qrow;
  wire  [3:0]  m0 = reset ? 4'hF : w0 ? jw_m : {4{k_done && j_f}};
  wire  [3:0]  m1 = reset ? 4'hF : w1 ? jw_m : {4{k_done && !j_f}};
  draw_ram j0 (.clk, .we(m0), .wa(a0), .wd({4{(w0 && !reset) ? {1'b1, jw_d} : 9'd0}}), .re(k_step), .ra(k_row), .q(j0_q));
  draw_ram j1 (.clk, .we(m1), .wa(a1), .wd({4{(w1 && !reset) ? {1'b1, jw_d} : 9'd0}}), .re(k_step), .ra(k_row), .q(j1_q));

  // ------------------------------------------------------------------ output
  logic [31:0] a_d;
  logic [3:0]  a_m;
  wire  [7:0]  pix  = cm_q[{p3_b, 3'b000} +: 8];
  wire  [3:0]  o_m  = a_m | (p3_skip ? 4'd0 : (4'd1 << p3.lane));
  assign       ce   = !p3_v || (p3.col ? j_acc : (!p3.emit || (o_ok && !j_fe && !k_busy)));
  always_ff @(posedge clk) begin
    if (sys_ce && vga_ready) vga_we <= 1'b0;
    if (k_done && k_m != 4'd0) begin
      vga_we   <= 1'b1;
      vga_addr <= k_qa;
      vga_data <= {k_q[3][7:0], k_q[2][7:0], k_q[1][7:0], k_q[0][7:0]};
      vga_mask <= k_m;
    end
    if (ce && p3_v && !p3.col) begin
      a_d[{p3.lane, 3'b000} +: 8] <= pix;
      if (!p3_skip) a_m[p3.lane] <= 1'b1;
      if (p3.emit) begin
        a_m      <= 4'd0;
        vga_we   <= |o_m;
        vga_addr <= p3.dst;
        vga_data <= a_d;
        vga_data[{p3.lane, 3'b000} +: 8] <= pix;
        vga_mask <= o_m;
      end
    end
    if (reset) begin vga_we <= 1'b0; a_m <= 4'd0; end
  end

  always_ff @(posedge clk) busy_cmd <= s_v || q_push || q_v || (q_n != 8'd0) || e_busy || e_dirty;
  always_ff @(posedge clk)
    busy <= s_v || q_push || q_v || e_busy || e_dirty || (q_n != 8'd0) || b_we || c_v || (b_n != '0) || (fs != F_IDLE) || !p_empty || j_fe || jw_v || k_busy || vga_we;
endmodule

// DDR3 port shared by ram_direct (first), the step engine and the unit's 16-word reads. A request stays
// up until it is taken; read data comes back in request order, so a short queue remembers whose
// burst is next (ram_direct has at most two outstanding, the others one each).
module doom_ddr_arb (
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
    input  logic [24:0] u_addr,
    output logic        u_ack,
    output logic        u_valid,

    input  logic        s_req,          // step engine: reads of 4 words or one write
    input  logic        s_we,
    input  logic [24:0] s_addr,
    input  logic [31:0] s_din,
    input  logic [7:0]  s_be,
    output logic        s_ack,
    output logic        s_valid,

    output logic        m_rd,
    output logic        m_we,
    output logic [24:0] m_addr,
    output logic [7:0]  m_burst,
    output logic [63:0] m_din,
    output logic [7:0]  m_be,
    input  logic        m_busy,
    input  logic        m_valid
);
  logic       gnt, gs;        // granted to the unit; to the step engine
  logic [3:0] own, ows;       // [0] = the burst whose data comes next
  logic [4:0] cnt [0:3];
  logic [2:0] n;

  assign m_rd    = gnt || (gs && !s_we) || (!gs && c_rd);
  assign m_we    = gs ? s_we : (!gnt && c_we);
  assign m_addr  = gnt ? u_addr : gs ? s_addr : c_addr;
  assign m_burst = gnt ? 8'd16 : gs ? (s_we ? 8'd1 : 8'd4) : c_burst;
  assign m_din   = gs ? {2{s_din}} : c_din;
  assign m_be    = gs ? s_be : c_be;
  assign c_busy  = gnt || gs || m_busy;
  assign u_ack   = gnt && !m_busy;
  assign s_ack   = gs && !m_busy;
  assign c_valid = m_valid && !own[0] && !ows[0];
  assign u_valid = m_valid && own[0];
  assign s_valid = m_valid && ows[0];

  wire        push = m_rd && !m_busy;
  wire        pop  = m_valid && (cnt[0] == 5'd1);
  wire  [2:0] at   = n - 3'(pop);
  always_ff @(posedge clk) begin
    if (gnt || gs) begin
      gnt <= gnt && m_busy;
      gs  <= gs && m_busy;
    end else if (!c_rd && !c_we) begin
      gs  <= s_req;
      gnt <= u_req && !s_req;
    end
    if (m_valid) cnt[0] <= cnt[0] - 5'd1;
    if (pop) begin
      own <= {1'b0, own[3:1]};
      ows <= {1'b0, ows[3:1]};
      for (int k = 0; k < 3; k++) cnt[k] <= cnt[k + 1];
    end
    if (push) begin
      own[at[1:0]] <= gnt;
      ows[at[1:0]] <= gs;
      cnt[at[1:0]] <= m_burst[4:0];
    end
    n <= at + 3'(push);
    if (reset) begin gnt <= 1'b0; gs <= 1'b0; n <= '0; own <= '0; ows <= '0; end
  end
endmodule
