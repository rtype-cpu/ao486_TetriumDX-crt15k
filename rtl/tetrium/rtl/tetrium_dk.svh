// SPDX-License-Identifier: GPL-3.0-or-later
// Pieces of the Build engine's drawing loops (Duke Nukem 3D, Blood) and Quake's (decode: "Build's loops"): what the
// uop of a piece does in A.  Four results: A and B from adders (B one clock later, in A2, with A's carry
// or alone), X rotated and masked, Y shifted and masked.
// what a piece does
localparam logic [5:0] DK_V1 = 6'd0, DK_V2 = 6'd1, DK_V3 = 6'd2, DK_V5 = 6'd3, DK_V6 = 6'd4, DK_V7 = 6'd5, DK_V8L = 6'd6, DK_H1 = 6'd7,
                       DK_H2 = 6'd8, DK_H3 = 6'd9, DK_H4 = 6'd10, DK_H5 = 6'd11, DK_H6 = 6'd12, DK_H7 = 6'd13, DK_H5L = 6'd14, DK_H8 = 6'd15,
                       DK_M1 = 6'd16, DK_M2 = 6'd17, DK_M3 = 6'd18, DK_M3B = 6'd19, DK_M4 = 6'd20, DK_M6 = 6'd21, DK_M7 = 6'd22, DK_M8 = 6'd23,
                       DK_S1 = 6'd24, DK_S2 = 6'd25, DK_S3 = 6'd26, DK_S4 = 6'd27,
                       DK_D1 = 6'd28, DK_D2 = 6'd29, DK_D3 = 6'd30, DK_D4 = 6'd31, DK_D5 = 6'd32, DK_L2 = 6'd33, DK_L1 = 6'd34, DK_L3 = 6'd35, DK_L4 = 6'd36, DK_L6 = 6'd37, DK_L7 = 6'd38, DK_W1 = 6'd39;
// the pieces in the order of the loops (dk_s): walls 0-6, floors 7-17, see-through walls 18-27, slopes 28-31;
// Quake: depth values 32-36, lighting 37-42, walls 43
localparam logic [5:0] DS_V2 = 6'd1, DS_V8L = 6'd6, DS_H3 = 6'd9, DS_H5 = 6'd12, DS_M2 = 6'd19, DS_S2 = 6'd29, DS_D1 = 6'd32, DS_L1 = 6'd37, DS_L6 = 6'd41, DS_W1 = 6'd43,
                       DS_H1 = 6'd7, DS_S3 = 6'd30, DS_S4 = 6'd31, DS_D3 = 6'd34, DS_D5 = 6'd36, DS_L3 = 6'd39;
function automatic logic [5:0] dk_nx(input logic [5:0] s);
  case (s)
    6'd6:    dk_nx = 6'd0;
    6'd17:   dk_nx = 6'd7;
    6'd27:   dk_nx = 6'd18;
    6'd31:   dk_nx = 6'd28;
    6'd36:   dk_nx = 6'd32;
    6'd40:   dk_nx = 6'd37;
    6'd42:   dk_nx = 6'd37;
    6'd43:   dk_nx = 6'd43;
    default: dk_nx = s + 6'd1;
  endcase
endfunction
function automatic logic [5:0] dk_id(input logic [5:0] s);
  case (s)
    6'd0: dk_id = DK_V1;
    6'd1: dk_id = DK_V2;
    6'd2: dk_id = DK_V3;
    6'd3: dk_id = DK_V5;
    6'd4: dk_id = DK_V6;
    6'd5: dk_id = DK_V7;
    6'd6: dk_id = DK_V8L;
    6'd7: dk_id = DK_H1;
    6'd8: dk_id = DK_H2;
    6'd9: dk_id = DK_H3;
    6'd10: dk_id = DK_H4;
    6'd11: dk_id = DK_H2;
    6'd12: dk_id = DK_H5;
    6'd13: dk_id = DK_H6;
    6'd14: dk_id = DK_H7;
    6'd15: dk_id = DK_H5L;
    6'd16: dk_id = DK_H2;
    6'd17: dk_id = DK_H8;
    6'd18: dk_id = DK_M1;
    6'd19: dk_id = DK_M2;
    6'd20: dk_id = DK_M3;
    6'd21: dk_id = DK_M3B;
    6'd22: dk_id = DK_M4;
    6'd23: dk_id = DK_M3;
    6'd24: dk_id = DK_M6;
    6'd25: dk_id = DK_M7;
    6'd26: dk_id = DK_M3;
    6'd27: dk_id = DK_M8;
    6'd28: dk_id = DK_S1;
    6'd29: dk_id = DK_S2;
    6'd30: dk_id = DK_S3;
    6'd31: dk_id = DK_S4;
    6'd32: dk_id = DK_D1;
    6'd33: dk_id = DK_D2;
    6'd34: dk_id = DK_D3;
    6'd35: dk_id = DK_D4;
    6'd36: dk_id = DK_D5;
    6'd37: dk_id = DK_L1;
    6'd38: dk_id = DK_L2;
    6'd39: dk_id = DK_L3;
    6'd40: dk_id = DK_L4;
    6'd41: dk_id = DK_L6;
    6'd42: dk_id = DK_L7;
    6'd43: dk_id = DK_W1;
    default: dk_id = '0;
  endcase
endfunction
// its bytes
function automatic logic [4:0] dk_len(input logic [5:0] s);
  case (s)
    6'd0: dk_len = 5'd11;
    6'd1: dk_len = 5'd12;
    6'd2: dk_len = 5'd11;
    6'd3: dk_len = 5'd14;
    6'd4: dk_len = 5'd9;
    6'd5: dk_len = 5'd12;
    6'd6: dk_len = 5'd14;
    6'd7: dk_len = 5'd10;
    6'd8: dk_len = 5'd12;
    6'd9: dk_len = 5'd9;
    6'd10: dk_len = 5'd10;
    6'd11: dk_len = 5'd12;
    6'd12: dk_len = 5'd11;
    6'd13: dk_len = 5'd11;
    6'd14: dk_len = 5'd15;
    6'd15: dk_len = 5'd16;
    6'd16: dk_len = 5'd12;
    6'd17: dk_len = 5'd11;
    6'd18: dk_len = 5'd10;
    6'd19: dk_len = 5'd12;
    6'd20: dk_len = 5'd4;
    6'd21: dk_len = 5'd5;
    6'd22: dk_len = 5'd8;
    6'd23: dk_len = 5'd4;
    6'd24: dk_len = 5'd11;
    6'd25: dk_len = 5'd12;
    6'd26: dk_len = 5'd4;
    6'd27: dk_len = 5'd11;
    6'd28: dk_len = 5'd14;
    6'd29: dk_len = 5'd8;
    6'd30: dk_len = 5'd10;
    6'd31: dk_len = 5'd7;
    6'd32: dk_len = 5'd9;
    6'd33: dk_len = 5'd12;
    6'd34: dk_len = 5'd9;
    6'd35: dk_len = 5'd10;
    6'd36: dk_len = 5'd6;
    6'd37: dk_len = 5'd10;
    6'd38: dk_len = 5'd10;
    6'd39: dk_len = 5'd9;
    6'd40: dk_len = 5'd8;
    6'd41: dk_len = 5'd9;
    6'd42: dk_len = 5'd8;
    6'd43: dk_len = 5'd8;
    default: dk_len = '0;
  endcase
endfunction
// its bytes less one (a table: no subtraction behind the choice of the piece)
function automatic logic [3:0] dk_lm(input logic [5:0] s);
  dk_lm = '0;
  for (int i = 0; i < 64; i++) if (s == 6'(i)) dk_lm = 4'(dk_len(6'(i)) - 5'd1);
endfunction
// its imm32 behind this many bytes (0: 8), where it has one
function automatic logic [2:0] dk_ip(input logic [5:0] s);
  case (s)
    6'd25, 6'd1, 6'd8, 6'd11, 6'd16, 6'd19: dk_ip = 3'd2;      // M7 V2 H2 M2
    6'd14:   dk_ip = 3'd5;       // H7
    6'd27:   dk_ip = 3'd7;       // M8
    default: dk_ip = 3'd0;
  endcase
endfunction
// no disp32: none, or a disp8 by the modrm byte
function automatic logic dk_d8(input logic [5:0] s);
  dk_d8 = (s == DS_H1) || (s == DS_S4) || (s == DS_D3) || (s == DS_D5) || (s == DS_L1) || (s == DS_L3) || (s == DS_L6);
endfunction
// its uop: a load (5: FO_LD), a store (3: DK_ST, DK_STX), registers only (6: FO_RG), shifts or compares in E (7: DK_SH)
function automatic logic [2:0] dk_cls(input logic [5:0] s);
  case (s)
    6'd0: dk_cls = 3'd6;
    6'd1: dk_cls = 3'd6;
    6'd2: dk_cls = 3'd5;
    6'd3: dk_cls = 3'd7;
    6'd4: dk_cls = 3'd5;
    6'd5: dk_cls = 3'd5;
    6'd6: dk_cls = 3'd3;
    6'd7: dk_cls = 3'd3;
    6'd8: dk_cls = 3'd6;
    6'd9: dk_cls = 3'd5;
    6'd10: dk_cls = 3'd6;
    6'd11: dk_cls = 3'd6;
    6'd12: dk_cls = 3'd5;
    6'd13: dk_cls = 3'd5;
    6'd14: dk_cls = 3'd7;
    6'd15: dk_cls = 3'd5;
    6'd16: dk_cls = 3'd6;
    6'd17: dk_cls = 3'd5;
    6'd18: dk_cls = 3'd6;
    6'd19: dk_cls = 3'd6;
    6'd20: dk_cls = 3'd7;
    6'd21: dk_cls = 3'd7;
    6'd22: dk_cls = 3'd7;
    6'd23: dk_cls = 3'd7;
    6'd24: dk_cls = 3'd5;
    6'd25: dk_cls = 3'd5;
    6'd26: dk_cls = 3'd7;
    6'd27: dk_cls = 3'd7;
    6'd28: dk_cls = 3'd6;
    6'd29: dk_cls = 3'd6;
    6'd30: dk_cls = 3'd5;
    6'd31: dk_cls = 3'd3;
    6'd32: dk_cls = 3'd6;
    6'd33: dk_cls = 3'd6;
    6'd34: dk_cls = 3'd3;
    6'd35: dk_cls = 3'd6;
    6'd36: dk_cls = 3'd3;
    6'd37: dk_cls = 3'd5;
    6'd38: dk_cls = 3'd5;
    6'd39: dk_cls = 3'd3;
    6'd40: dk_cls = 3'd5;
    6'd41: dk_cls = 3'd5;
    6'd42: dk_cls = 3'd5;
    6'd43: dk_cls = 3'd6;
    default: dk_cls = '0;
  endcase
endfunction
// ... the second form of it: V8L (DK_STX), L1 and L6 (DK_ROR), W1 (DK_ADS)
function automatic logic dk_md(input logic [5:0] s); dk_md = (s == 6'd6) || (s == 6'd37) || (s == 6'd41) || (s == 6'd43); endfunction
// its fixed bytes, the first at the top: which bits count, and their values (shift counts: 16 and more)
function automatic logic [255:0] dk_pat(input logic [5:0] s);
  case (s)
    6'd0: dk_pat = {128'hFFFF_10FF_FFFF_FF00_0000_0000_0000_0000, 128'hC1E9_108B_DE81_E300_0000_0000_0000_0000};
    6'd1: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h81C2_0000_0000_81D6_0000_0000_0000_0000};
    6'd2: dk_pat = {128'hFFFF_0000_0000_FFFF_FFFF_1000_0000_0000, 128'h8A9B_0000_0000_8BC5_C1E8_1000_0000_0000};
    6'd3: dk_pat = {128'hFFFF_FFFF_FFFF_FF00_0000_00FF_FF00_0000, 128'h8BDD_C1E1_1081_E300_0000_0080_C200_0000};
    6'd4: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h8A80_0000_0000_80D6_0000_0000_0000_0000};
    6'd5: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h8A9B_0000_0000_81D5_0000_0000_0000_0000};
    6'd6: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_FFFF_0000, 128'h898F_0000_0000_81C7_0000_0000_8BCE_0000};
    6'd7: dk_pat = {128'hFFFF_FFFF_00FF_0000_0000_0000_0000_0000, 128'h891F_C1C0_0025_0000_0000_0000_0000_0000};
    6'd8: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h81EE_0000_0000_81DA_0000_0000_0000_0000};
    6'd9: dk_pat = {128'hFFFF_00FF_FF00_0000_0000_0000_0000_0000, 128'h83EF_008A_8800_0000_0000_0000_0000_0000};
    6'd10: dk_pat = {128'hFFFF_FFFF_00FF_0000_0000_0000_0000_0000, 128'h8BC2_C1C0_0025_0000_0000_0000_0000_0000};
    6'd11: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h81EE_0000_0000_81DA_0000_0000_0000_0000};
    6'd12: dk_pat = {128'hFFFF_0000_0000_FFFF_FFFF_0000_0000_0000, 128'h8A88_0000_0000_8BC2_C1C0_0000_0000_0000};
    6'd13: dk_pat = {128'hFFFF_0000_0000_FF00_0000_0000_0000_0000, 128'h8A99_0000_0000_2500_0000_0000_0000_0000};
    6'd14: dk_pat = {128'hFFFF_FFFF_FF00_0000_00FF_FF00_0000_0000, 128'hC1E3_1081_EE00_0000_0081_DA00_0000_0000};
    6'd15: dk_pat = {128'hFFFF_0000_0000_FFFF_FFFF_00FF_0000_0000, 128'h8A88_0000_0000_8BC2_C1C0_0025_0000_0000};
    6'd16: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h81EE_0000_0000_81DA_0000_0000_0000_0000};
    6'd17: dk_pat = {128'hFFFF_0000_0000_FFFF_FFFF_0000_0000_0000, 128'h8A88_0000_0000_8BC2_83ED_0000_0000_0000};
    6'd18: dk_pat = {128'hFFFF_FFFF_FFFF_10FF_FF10_0000_0000_0000, 128'h8BC5_8BDE_C1E8_10C1_EB10_0000_0000_0000};
    6'd19: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h81C5_0000_0000_81C6_0000_0000_0000_0000};
    6'd20: dk_pat = {128'hFFFF_FFFF_0000_0000_0000_0000_0000_0000, 128'h3CFF_12D2_0000_0000_0000_0000_0000_0000};
    6'd21: dk_pat = {128'hFFFF_FFFF_FF00_0000_0000_0000_0000_0000, 128'h80FB_FF12_D200_0000_0000_0000_0000_0000};
    6'd22: dk_pat = {128'hFFFF_FFFF_10FF_FFFF_0000_0000_0000_0000, 128'h8BC2_C1E8_10C1_E310_0000_0000_0000_0000};
    6'd23: dk_pat = {128'hFFFF_FFFF_0000_0000_0000_0000_0000_0000, 128'h3CFF_12D2_0000_0000_0000_0000_0000_0000};
    6'd24: dk_pat = {128'hFFFF_0000_0000_FFFF_FFFF_1000_0000_0000, 128'h8AB8_0000_0000_8BC1_C1E8_1000_0000_0000};
    6'd25: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h81C1_0000_0000_8A80_0000_0000_0000_0000};
    6'd26: dk_pat = {128'hFFFF_FFFF_0000_0000_0000_0000_0000_0000, 128'h3CFF_12D2_0000_0000_0000_0000_0000_0000};
    6'd27: dk_pat = {128'hFFFF_FFFF_FFFF_FF00_0000_0000_0000_0000, 128'hC0E2_0433_C081_C700_0000_0000_0000_0000};
    6'd28: dk_pat = {128'hFFFF_10FF_FFFF_FF10_FFFF_0000_0000_0000, 128'hC1EB_1003_F1C1_EA10_81E3_0000_0000_0000};
    6'd29: dk_pat = {128'hFFFF_FFFF_0000_0000_0000_0000_0000_0000, 128'h03F8_81C5_0000_0000_0000_0000_0000_0000};
    6'd30: dk_pat = {128'hFFFF_FF00_0000_00FF_FFFF_0000_0000_0000, 128'h8B9C_2400_0000_0083_EC04_0000_0000_0000};
    6'd31: dk_pat = {128'hFFFF_FFFF_FFFF_FF00_0000_0000_0000_0000, 128'h8BDE_8845_008B_D700_0000_0000_0000_0000};
    6'd32: dk_pat = {128'hFFFF_FFFF_FFFF_10FF_FF00_0000_0000_0000, 128'h89D0_01DA_C1E8_1089_D600_0000_0000_0000};
    6'd33: dk_pat = {128'hFFFF_FFFF_0000_0000_FFFF_FFFF_0000_0000, 128'h01DA_81E6_0000_0000_09F0_89D5_0000_0000};
    6'd34: dk_pat = {128'hFFFF_FFFF_FFFF_10FF_FF00_0000_0000_0000, 128'h8907_01DA_C1ED_1089_D600_0000_0000_0000};
    6'd35: dk_pat = {128'hFFFF_FFFF_0000_0000_FFFF_0000_0000_0000, 128'h01DA_81E6_0000_0000_09F5_0000_0000_0000};
    6'd36: dk_pat = {128'hFFFF_00FF_FF00_0000_0000_0000_0000_0000, 128'h896F_0083_C700_0000_0000_0000_0000_0000};
    6'd37: dk_pat = {128'hFFFF_00FF_FFFF_FFFF_FFFF_0000_0000_0000, 128'h8A4E_0088_F701_EAC1_C810_0000_0000_0000};
    6'd38: dk_pat = {128'hFFFF_FFFF_FFFF_0000_0000_0000_0000_0000, 128'h88F5_01EA_8AA3_0000_0000_0000_0000_0000};
    6'd39: dk_pat = {128'hFFFF_00FF_FFFF_FFFF_FF00_0000_0000_0000, 128'h8947_0088_F701_EA88_F500_0000_0000_0000};
    6'd40: dk_pat = {128'hFFFF_FFFF_0000_0000_0000_0000_0000_0000, 128'h01EA_8AA3_0000_0000_0000_0000_0000_0000};
    6'd41: dk_pat = {128'hFFFF_FFFF_FFFF_FFFF_FF00_0000_0000_0000, 128'h8A0E_88F7_01EA_C1C8_1000_0000_0000_0000};
    6'd42: dk_pat = {128'hFFFF_FFFF_0000_0000_0000_0000_0000_0000, 128'h88F5_8AA3_0000_0000_0000_0000_0000_0000};
    6'd43: dk_pat = {128'hFFFF_0000_0000_FFFF_0000_0000_0000_0000, 128'h0315_0000_0000_19C9_0000_0000_0000_0000};
    default: dk_pat = '0;
  endcase
endfunction
// bit i of the code against them, by {bit, piece}
function automatic logic [127:0] dk_bit(input int i);
  logic [255:0] p;
  for (int s = 0; s < 64; s++) begin
    p = dk_pat(6'(s));
    dk_bit[s]      = !p[128 + i] || !p[i];
    dk_bit[64 + s] = !p[128 + i] || p[i];
  end
endfunction
// flags: none, of the masked X / Y, of X / Y shifted right, of X rotated, of A, of B, from E
localparam logic [3:0] DF_NO = 4'd0, DF_LX = 4'd1, DF_LY = 4'd2, DF_SX = 4'd3, DF_SY = 4'd4, DF_RX = 4'd5, DF_A = 4'd6,
                       DF_B = 4'd7, DF_E = 4'd8;
// what goes on to E: register writes (GPR number) from the A-side values siv, dvv, cxv
typedef struct packed {
  logic        s3, s5, s6, d2, d5, d6, d7, c0, c2, c5;
  logic        hb, hc, hn;   // BH / CH from DH; hn: CH from the new one (A's result)
  logic        v;
  logic [2:0]  fwe;          // flags written: AF, SF ZF PF, CF OF
  logic        fe;           // flags from E
} dkw_t;
localparam int DKW_W = 18;
typedef struct packed {
  dkw_t        w;            // (its flags are filled in in A)
  logic        c1, w4;       // ECX from cxv, ESP from spv
  logic        av;           // A: a register (all but AX) + imm / DX / CX / AX, to siv, dvv, spv
  logic [2:0]  ar;           //    its number
  logic [1:0]  ak;           //    0 imm, 1 DX, 2 CX, 3 AX
  logic        sub;          //    A and B subtract
  logic        a8, a8h;      //    a byte: DL + imm8 / DH + imm8 + CF
  logic        ac;           //    + CF (of the byte addition in the piece before, else the architectural one)
  logic        ca;           //    to cxv
  logic        bv, bc, bd;   // B: SI DX BP + disp (+ A's carry), to dvv or siv
  logic [2:0]  br;
  logic [2:0]  xs;           // X: source; to cxv
  logic        xv, xz, xo;   //    (xz: zero; xo: X | Y)
  logic        yv;           // Y: into BX, by siv
  logic [2:0]  ys;
  logic [4:0]  xr;           // X rotated right by,
  logic        ysh;          // Y shifted right by
  logic [3:0]  yr;           //    16 + this
  logic [31:0] xm, ym;       // masks
  logic [3:0]  fk;
} dk_t;
localparam int DKT_W = DKW_W + 107;
