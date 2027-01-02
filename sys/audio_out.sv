//============================================================================
//
//  MiSTer Audio mixing & filtering
//  (c)2020-2026 Alexey Melnikov
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//
//============================================================================

module audio_out
#(
	parameter CLK_RATE = 24576000
)
(
	input        reset,
	input        clk,

	//0 - 48KHz, 1 - 96KHz
	input        sample_rate,

	input  [31:0] flt_rate,
	input  [39:0] cx,
	input   [7:0] cx0,
	input   [7:0] cx1,
	input   [7:0] cx2,
	input  [23:0] cy0,
	input  [23:0] cy1,
	input  [23:0] cy2,

	input  [4:0] att,
	input  [1:0] boost,
	input  [1:0] mix,

	input        is_signed,
	input [15:0] core_l,
	input [15:0] core_r,

	input [15:0] alsa_l,
	input [15:0] alsa_r,

	// I2S
	output       i2s_bclk,
	output       i2s_lrclk,
	output       i2s_data,

	// SPDIF
   output       spdif,

	// Sigma-Delta DAC
	output       dac_l,
	output       dac_r
);

localparam AUDIO_RATE = 48000;
localparam AUDIO_DW = 16;

localparam CE_RATE = AUDIO_RATE*AUDIO_DW*8;
localparam CE_DIV  = CLK_RATE/CE_RATE;          // 4: a power of two, as CLK_RATE is 512 * AUDIO_RATE

reg mclk_ce;
always @(posedge clk) begin
	reg [$clog2(CE_DIV)-1:0] cnt = 0;

	cnt     <= cnt + 1'd1;
	mclk_ce <= &(cnt | {sample_rate, {$clog2(CE_DIV)-1{1'b0}}});
end

reg i2s_ce;
always @(posedge clk) begin
	reg div;
	i2s_ce <= 0;
	if(mclk_ce) begin
		div <= ~div;
		i2s_ce <= div;
	end
end

i2s i2s
(
	.reset(reset),

	.clk(clk),
	.ce(i2s_ce),

	.sclk(i2s_bclk),
	.lrclk(i2s_lrclk),
	.sdata(i2s_data),

	.left_chan(al),
	.right_chan(ar)
);

spdif toslink
(
	.rst_i(reset),

	.clk_i(clk),
	.bit_out_en_i(mclk_ce),

	.sample_i({ar,al}),
	.spdif_o(spdif)
);

sigma_delta_dac #(15) sd_l
(
	.CLK(clk),
	.RESET(reset),
	.DACin({~al[15], al[14:0]}),
	.DACout(dac_l)
);

sigma_delta_dac #(15) sd_r
(
	.CLK(clk),
	.RESET(reset),
	.DACin({~ar[15], ar[14:0]}),
	.DACout(dac_r)
);

reg sample_ce;
always @(posedge clk) begin
	reg [8:0] div = 0;
	reg [1:0] add = 0;

	div <= div + add;
	if(!div) begin
		div <= 2'd1 << sample_rate;
		add <= 2'd1 << sample_rate;
	end

	sample_ce <= !div;
end

// flt_rate times 2 (both channels) a second; the sum is kept as its distance from CLK_RATE, for one adder
wire flt_ce = ~flt_acc[32];
reg [32:0] flt_acc = 0;
always @(posedge clk) flt_acc <= flt_acc + {1'b0, flt_rate[30:0], 1'b0} - (flt_acc[32] ? 33'd0 : 33'(CLK_RATE));

reg [15:0] cl,cr;
always @(posedge clk) begin
	reg [15:0] cl1,cl2;
	reg [15:0] cr1,cr2;

	cl1 <= core_l; cl2 <= cl1;
	if(cl2 == cl1) cl <= cl2;

	cr1 <= core_r; cr2 <= cr1;
	if(cr2 == cr1) cr <= cr2;
end

reg a_en1 = 0, a_en2 = 0;
always @(posedge clk, posedge reset) begin
	reg  [1:0] dly1 = 0;
	reg [14:0] dly2 = 0;

	if(reset) begin
		dly1 <= 0;
		dly2 <= 0;
		a_en1 <= 0;
		a_en2 <= 0;
	end
	else begin
		if(flt_ce) begin
			if(~&dly1) dly1 <= dly1 + 1'd1;
			else a_en1 <= 1;
		end

		if(sample_ce) begin
			if(!dly2[13+sample_rate]) dly2 <= dly2 + 1'd1;
			else a_en2 <= 1;
		end
	end
end

wire [15:0] acl, acr;
IIR_filter #(.use_params(0)) IIR_filter
(
	.clk(clk),
	.reset(reset),

	.ce(flt_ce & a_en1),
	.sample_ce(sample_ce),

	.cx(cx),
	.cx0(cx0),
	.cx1(cx1),
	.cx2(cx2),
	.cy0(cy0),
	.cy1(cy1),
	.cy2(cy2),

	.input_l({~is_signed ^ cl[15], cl[14:0]}),
	.input_r({~is_signed ^ cr[15], cr[14:0]}),
	.output_l(acl),
	.output_r(acr)
);

// Both channels go through one DC blocker and mixer, left first, after every sample_ce.
reg [3:0] step = 0;
reg       side = 0;                // 1: right
wire      turn = step == 4;
always @(posedge clk) begin
	if(sample_ce)     {side, step} <= {1'b0, 4'd1};
	else if(turn)     {side, step} <= side ? 5'd0 : {1'b1, 4'd1};
	else if(step)     step <= step + 1'd1;
end

// DC blocker: y = y - y/512 + d - d/1024, d the input's change (at 96 kHz: half of both).
// The registers of the two channels swap places at the end of each turn.
reg  signed [15:0] x_a, x_b;       // the sample before: of this channel, of the other
reg  signed [39:0] y_a, y_b;
wire        [15:0] din = side ? acr : acl;
wire signed [16:0] d   = {din[15], din} - {x_a[15], x_a};
wire signed [28:0] dx  = sample_rate ? {d[16], d, 11'd0} - {{12{d[16]}}, d} : {d[16], d, 11'd0} - {{11{d[16]}}, d, 1'd0};
wire signed [39:0] y1  = y_a - (sample_rate ? {{10{y_a[39]}},y_a[39:10]} : {{9{y_a[39]}},y_a[39:9]});
wire signed [39:0] y0  = y1 + {dx[27:0], 12'd0};

always @(posedge clk) if(step == 1) begin
	x_b <= din; x_a <= x_b;
	y_b <= ^y0[39:38] ? {{2{y0[39]}},{38{y0[38]}}} : y0;
	y_a <= y_b;
end

wire [15:0] ad = a_en2 ? y_b[38:23] : 16'd0;

// boost, Linux audio, the other channel, volume
localparam boost_f1 = 4;
localparam boost_a1 = 2;
localparam boost_x1 = ((32767 * (boost_f1 - 1)) / ((boost_f1 * boost_a1) - 1)) + 1;
localparam boost_b1 = boost_x1 * boost_a1;

localparam boost_f2 = 8;
localparam boost_a2 = 4;
localparam boost_x2 = ((32767 * (boost_f2 - 1)) / ((boost_f2 * boost_a2) - 1)) + 1;
localparam boost_b2 = boost_x2 * boost_a2;

reg         [15:0] v;
reg                neg;
reg signed  [16:0] a2;
reg signed  [15:0] pre_a, pre_b;   // half the sum before the other channel goes in: pre_b the other's of the sample before
reg         [15:0] al, ar, al_next;

wire        [15:0] v_x  = v - (boost[1] ? boost_x2[15:0] : boost_x1[15:0]);
wire        [15:0] v1   = (v < (boost[1] ? boost_x2[15:0] : boost_x1[15:0])) ? (boost[1] ? {v[13:0], 2'd0} : {v[14:0], 1'd0}) :
                          (boost[1] ? {3'd0, v_x[15:3]} + boost_b2[15:0] : {2'd0, v_x[15:2]} + boost_b1[15:0]);
wire signed [15:0] a1   = boost ? (neg ? -v1 : v1) : v;
wire        [15:0] alsa = side ? alsa_r : alsa_l;

reg signed  [16:0] a3;
always_comb begin
	case(mix)
		0: a3 = a2;
		1: a3 = a2 - $signed(a2[16:3]) + $signed(pre_b[15:2]);
		2: a3 = a2 - $signed(a2[16:2]) + $signed(pre_b[15:1]);
		3: a3 = {a2[16],a2[16:1]} + {pre_b[15],pre_b};
	endcase
end
wire signed [16:0] a4   = att[4] ? 17'sd0 : a3 >>> att[3:0];
wire        [15:0] clip = ^a4[16:15] ? {a4[16],{15{a4[15]}}} : a4[15:0];

always @(posedge clk) begin
	if(step == 2) begin
		neg <= ad[15];
		v   <= (ad[15] && boost) ? -ad : ad;
	end
	if(step == 3) a2 <= {a1[15],a1} + {alsa[15],alsa};
	if(turn) begin
		if(~side) begin
			al_next <= clip;
			pre_b   <= pre_a;
			pre_a   <= a2[16:1];
		end
		else begin
			al      <= al_next;
			ar      <= clip;
			pre_b   <= a2[16:1];
		end
	end
end

endmodule
