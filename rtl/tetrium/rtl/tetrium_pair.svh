// SPDX-License-Identifier: GPL-3.0-or-later
// Pairs: a simple register instruction or a Jcc that goes down the pipeline together with the
// instruction in front of it (the "rider").  The first instruction is any one with a single uop
// that writes at most one general register from E; it keeps the address stages, the memory port,
// the microcode and every fault for itself.  The rider only reads and writes 32-bit general
// registers and the arithmetic flags, or is a Jcc.  It can't fault, so a fault, a flush or a kill
// takes both instructions and execution starts over at the first.
//   rider forms (no prefix):  ADD OR AND SUB XOR CMP r,r / EAX,imm32 / r,imm32 / r,imm8
//     TEST r,r / EAX,imm32   MOV r,r / r,imm32   INC / DEC r   Jcc rel8 / rel32
// Pairs are formed only in 32-bit code with a code segment limit in pages and not in the limit's own
// page (so that a pair never ends beyond it), with no single step and no instruction breakpoint enabled
// (tetrium_exec e_prok).  A taken Jcc rider whose target is beyond the limit jumps to itself instead: it
// then comes alone and faults.
typedef struct packed {
  logic        h2;          // the first instruction went before it: a NOP is in front of it
  logic        v;           // there is a rider
  logic        j;           // it is a Jcc (condition cc; its target goes through the first one's branch fields)
  logic [3:0]  cc;
  logic        add, sub;    // result from the adder; A - B
  logic [1:0]  lc;          // else 0 A and B, 1 or, 2 xor, 3 B
  logic        wr;          // writes register d
  logic        wf;          // writes the flags
  logic        kc;          // but not CF (INC, DEC); Jcc: 6 bytes long
  logic [2:0]  d;           // destination and first operand
  logic [2:0]  b;           // second operand, unless
  logic        bi;          // it is the immediate
  logic [31:0] imm;
} rider_t;
localparam int RIDER_W = $bits(rider_t);

// length of the rider that starts with these two bytes, 0: none
function automatic logic [2:0] rider_len(input logic [7:0] o, input logic [7:0] m);
  logic m3, nc;
  m3 = (m[7:6] == 2'd3);
  nc = (o[5:4] != 2'b01);                       // not ADC / SBB
  rider_len = 3'd0;
  if (o[7:6] == 2'b00 && nc) begin
    if ((o[2:0] == 3'd1 || o[2:0] == 3'd3) && m3) rider_len = 3'd2;
    if (o[2:0] == 3'd5)                           rider_len = 3'd5;
  end
  if (o[7:4] == 4'h4)                             rider_len = 3'd1;
  if (o == 8'h83 && m3 && m[5:4] != 2'b01)        rider_len = 3'd3;
  if (o == 8'h81 && m3 && m[5:4] != 2'b01)        rider_len = 3'd6;
  if ((o == 8'h85 || o == 8'h89 || o == 8'h8B) && m3) rider_len = 3'd2;
  if (o == 8'hA9 || o[7:3] == 5'b10111)           rider_len = 3'd5;
  if (o[7:4] == 4'h7)                             rider_len = 3'd2;
  if (o == 8'h0F && m[7:4] == 4'h8)               rider_len = 3'd6;
endfunction

// the rider's fields from its bytes
function automatic rider_t rider_dec(input logic [47:0] y);
  rider_t r;
  logic [7:0] o, m;
  logic [2:0] f;
  o = y[7:0]; m = y[15:8];
  r = '0;
  r.v  = 1'b1;
  r.wr = 1'b1; r.wf = 1'b1;
  r.d  = m[2:0]; r.b = m[5:3];
  f    = o[5:3];
  r.imm = y[39:8];
  casez (o)
    8'b00??_?001: ;
    8'b00??_?011: begin r.d = m[5:3]; r.b = m[2:0]; end
    8'b00??_?101: begin r.d = 3'd0; r.bi = 1'b1; end
    8'h4?: begin r.d = o[2:0]; r.bi = 1'b1; r.imm = 32'd1; r.kc = 1'b1; f = o[3] ? 3'd5 : 3'd0; end
    8'h83: begin r.bi = 1'b1; r.imm = {{24{y[23]}}, y[23:16]}; f = m[5:3]; end
    8'h81: begin r.bi = 1'b1; r.imm = y[47:16]; f = m[5:3]; end
    8'h85: begin f = 3'd4; r.wr = 1'b0; end
    8'hA9: begin f = 3'd4; r.wr = 1'b0; r.d = 3'd0; r.bi = 1'b1; end
    8'h89: r.wf = 1'b0;
    8'h8B: begin r.d = m[5:3]; r.b = m[2:0]; r.wf = 1'b0; end
    8'b1011_1???: begin r.d = o[2:0]; r.bi = 1'b1; r.wf = 1'b0; end
    default: begin                               // Jcc
      r.j = 1'b1; r.wr = 1'b0; r.wf = 1'b0; r.bi = 1'b1;
      r.cc  = o[6] ? o[3:0] : m[3:0];
      r.imm = o[6] ? {{24{m[7]}}, m} : y[47:16];
      r.kc  = !o[6];                             // (the long form)
    end
  endcase
  if (r.wf) begin
    r.add = (f == 3'd0) || (f == 3'd5) || (f == 3'd7);
    r.sub = (f != 3'd0);
    r.lc  = (f == 3'd4) ? 2'd0 : (f == 3'd1) ? 2'd1 : 2'd2;
    if (f == 3'd7) r.wr = 1'b0;
  end else r.lc = 2'd3;
  return r;
endfunction

function automatic logic [RIDER_W-2:0] rider_nv(input rider_t r); rider_nv = r[RIDER_W-2:0]; endfunction   // (without h2)

// can the rider with these two bytes go with a first instruction that writes the registers w (fw: and
// the flags; fj: in a way a Jcc in the same cycle can use)
function automatic logic rider_ok(input logic [7:0] o, input logic [7:0] m, input logic [7:0] w, input logic fw, input logic fj);
  logic rm, rg, rx, ro;          // (which registers it reads; each looked up by itself, w is early)
  rm = 1'b0; rg = 1'b0; rx = 1'b0; ro = 1'b0;
  casez (o)
    8'b00??_?0?1, 8'h85, 8'h89, 8'h8B: begin rm = 1'b1; rg = 1'b1; end
    8'b00??_?101, 8'hA9: rx = 1'b1;
    8'h81, 8'h83:        rm = 1'b1;
    8'h4?, 8'b1011_1???: ro = 1'b1;
    default: ;
  endcase
  return !((rm && w[m[2:0]]) || (rg && w[m[5:3]]) || (rx && w[0]) || (ro && w[o[2:0]]) ||
           (!rm && !rx && !ro && fw && !fj));
endfunction

// first instruction of a pair: {ok, writes flags, a Jcc may use them, registers written}
function automatic logic [10:0] lead_dec(input logic p, input logic [7:0] o, input logic [7:0] m);
  logic ok, f, j, m3;
  logic [7:0] w, wrm, wrg, wop, wrmb, wrgb;
  m3 = (m[7:6] == 2'd3);
  ok = 1'b1; f = 1'b0; j = 1'b1; w = 8'h0;
  // (byte registers: AH - BH are lanes of the first four)
  wrm  = m3 ? 8'd1 << (o[0] ? m[2:0] : {1'b0, m[1:0]}) : 8'h0;
  wrg  = 8'd1 << (o[0] ? m[5:3] : {1'b0, m[4:3]});
  wop  = 8'd1 << o[2:0];
  if (p)
    casez (o)
      8'b1011_?11?: w = 8'd1 << m[5:3];                          // MOVZX MOVSX
      default: ok = 1'b0;
    endcase
  else
    casez (o)
      8'b00??_????: begin                                        // ALU
        ok = !(o[2] && o[1]); f = 1'b1; j = (o[5:4] != 2'b01);
        if (o[5:3] != 3'd7) w = o[2] ? 8'd1 : o[1] ? wrg : wrm;
      end
      8'h4?: begin f = 1'b1; w = wop; end                        // INC DEC
      8'b0101_0???, 8'h68, 8'h6A: w = 8'h10;                     // PUSH
      8'b0101_1???: w = 8'h10 | wop;                             // POP
      8'h80, 8'h81, 8'h83: begin f = 1'b1; j = (m[5:4] != 2'b01); if (m[5:3] != 3'd7) w = wrm; end
      8'h84, 8'h85, 8'hA8, 8'hA9: f = 1'b1;                      // TEST
      8'h88, 8'h89: w = wrm;
      8'h8A, 8'h8B: w = wrg;
      8'h8D: begin ok = !m3; w = wrg; end
      8'hA0, 8'hA1: w = 8'd1;
      8'hA2, 8'hA3: ;
      8'b1011_????: w = o[3] ? wop : 8'd1 << {1'b0, o[1:0]};     // MOV r, imm
      8'hC6, 8'hC7: begin ok = (m[5:3] == 3'd0); w = wrm; end
      8'hC0, 8'hC1, 8'hD0, 8'hD1: begin f = 1'b1; j = 1'b0; w = wrm; end
      8'hF6, 8'hF7: begin ok = (m[5:3] == 3'd0) || (m[5:3] == 3'd2) || (m[5:3] == 3'd3); f = !m[4] || m[3]; w = m[4] ? wrm : 8'h0; end
      8'hFE, 8'hFF: begin ok = (m[5:4] == 2'd0); f = 1'b1; w = wrm; end
      default: ok = 1'b0;
    endcase
  return {ok, f, j, w};
endfunction
