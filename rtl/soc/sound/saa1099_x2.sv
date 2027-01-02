//============================================================================
//
//  Two SAA1099 sound generators (Creative Music System / Game Blaster) in one circuit
//
//  Behaves like two of the saa1099 modules by Sorgelig (Copyright (C) 2016-2019), which it replaces; those
//  were based on SAA1099.v by Miguel Angel Rodriguez Jodar and SAASound by Dave Hooper.
//
//  The twelve voices, four noise generators and four envelopes take turns, one a clock: 16 clocks a round
//  (under half a microsecond). Registers and counters are in LUT RAM. A counter steps by the chip clocks
//  which came in the round before, and what it goes below zero by stays in it: the notes' periods
//  are exact, a single edge comes up to a round and a half later than in the real chip.
//  The noise generators' three fixed rates come from one divider.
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

module saa1099_x2
(
	input            clk_sys,
	input            ce,      // 7.16 MHz; at most every second clock
	input            rst_n,   // (low for 16 clocks or more)
	input            wr,      // one clock per write
	input            chip,
	input            a0,      // 0=data, 1=address
	input      [7:0] din,
	output reg [8:0] out_l,   // both chips added
	output reg [8:0] out_r
);

//------------------------------------------------------------------------------ rounds

// a round: {chip, half, n}; n = 0 the half's noise and envelope, 1 to 3 its voices
reg  [3:0] slot = 0;
always @(posedge clk_sys) slot <= slot + 1'd1;

wire       s_chip = slot[3];
wire       s_half = slot[2];
wire [1:0] s_n    = slot[1:0];
wire       s_gen  = s_n == 0;

reg  [3:0] steps;             // chip clocks in the round before
reg  [3:0] steps_cnt;
reg [10:0] div;               // for the noise
reg  [2:0] div_tick;          // it passed a multiple of 256, 512, 1024 in the round before
wire [10:0] div_next = div + steps_cnt + ce;
always @(posedge clk_sys) begin
	steps_cnt <= steps_cnt + ce;
	if(&slot) begin
		steps     <= steps_cnt + ce;
		steps_cnt <= 0;
		div       <= div_next;
		div_tick  <= {div_next[10] ^ div[10], div_next[9] ^ div[9], div_next[8] ^ div[8]};
	end
end

//------------------------------------------------------------------------------ registers

reg  [4:0] addr[2];
reg  [5:0] freq_en[2], noise_en[2];
reg  [3:0] noise_freq[2];
reg  [1:0] ctrl[2];           // {reset, sound on}

wire [4:0] a     = addr[chip];
wire       wr_d  = wr & ~a0;
wire [2:0] a_n   = a[2:0];                                              // the voice, 0 to 5
wire [2:0] a_hn  = (a_n < 3) ? {1'b0, a_n[1:0] + 2'd1} : {1'b1, a_n[1:0] - 2'd2};   // {half, n}

always @(posedge clk_sys) begin : regs
	integer i;
	if(~rst_n) for(i = 0; i < 2; i = i + 1) {addr[i], freq_en[i], noise_en[i], noise_freq[i], ctrl[i]} <= 0;
	else if(wr) begin
		if(a0) addr[chip] <= din[4:0];
		else case(a)
			'h14: freq_en[chip]    <= din[5:0];
			'h15: noise_en[chip]   <= din[5:0];
			'h16: noise_freq[chip] <= {din[5:4], din[1:0]};
			'h1C: ctrl[chip]       <= din[1:0];
			default: ;
		endcase
	end
end

// LUT RAMs: volumes; frequencies and, in a half's place 0, its envelope register; octaves, two to a word
wire       wr_vol = wr_d && a[4:3] == 0 && a_n < 6;
wire       wr_frq = wr_d && ((a[4:3] == 1 && a_n < 6) || a[4:1] == 'hC);
wire       wr_oct = wr_d && a[4:2] == 'b100 && a[1:0] != 3;
wire [3:0] wa     = ~rst_n ? slot : {chip, (a[4:3] == 1 || a[4:3] == 0) ? a_hn : {a[0], 2'b00}};
wire [7:0] wd     = ~rst_n ? 8'd0 : din;

wire [7:0] vol, frq, oct2;
wire [2:0] voice = {1'b0, s_n} - 3'd1 + (s_half ? 3'd3 : 3'd0);          // 0 to 5
tetrium_mlab #(.AW(4), .DW(8)) ram_vol(.clk(clk_sys), .we(wr_vol | ~rst_n), .waddr(wa), .wdata(wd), .raddr(slot), .rdata(vol));
tetrium_mlab #(.AW(4), .DW(8)) ram_frq(.clk(clk_sys), .we(wr_frq | ~rst_n), .waddr(wa), .wdata(wd), .raddr(slot), .rdata(frq));
tetrium_mlab #(.AW(3), .DW(8)) ram_oct(.clk(clk_sys), .we(wr_oct | ~rst_n), .waddr(rst_n ? {chip, a[1:0]} : slot[2:0]), .wdata(wd), .raddr({s_chip, voice[2:1]}), .rdata(oct2));
wire [2:0] oct = voice[0] ? oct2[6:4] : oct2[2:0];
wire [7:0] env = frq;                                                    // in place 0

// writes to an envelope register, or of its address, until its turn comes
reg  [3:0] ev_data, ev_addr;
wire [3:0] ev_bit = 4'b0001 << {chip, a0 ? din[0] : a[0]};
wire [3:0] s_bit  = {4{s_gen}} & (4'b0001 << {s_chip, s_half});
always @(posedge clk_sys) begin
	ev_data <= (ev_data & ~s_bit) | ({4{wr & ~a0 & (a[4:1] == 'hC)}}   & ev_bit);
	ev_addr <= (ev_addr & ~s_bit) | ({4{wr &  a0 & (din[4:1] == 'hC)}} & ev_bit);
end
wire e_data = |(ev_data & s_bit);
wire e_addr = |(ev_addr & s_bit);

//------------------------------------------------------------------------------ voices' counters

wire        rst = ~rst_n | ctrl[s_chip][1];

wire [18:0] st_q;                                                        // a voice: {counter, tone}; place 0: the envelope
wire [17:0] count  = st_q[18:1];
wire        tone   = st_q[0];
wire        pulse  = count[17] & ~rst;                                   // went below zero in the round before
wire  [8:0] frq_i  = 9'd511 - frq;
wire [17:0] period = {8'd0, frq_i, 1'b0} << (3'd7 - oct);
wire [17:0] count_next = (rst ? 18'd0 : count) + ((pulse | rst) ? period : 18'd0) - steps;
wire        tone_next  = ~rst & (tone ^ pulse);

reg   [3:0] pulse_noise, pulse_env;                                      // from the half's voices 0 and 1
always @(posedge clk_sys) begin
	if(s_n == 1) pulse_noise[{s_chip, s_half}] <= pulse;
	if(s_n == 2) pulse_env  [{s_chip, s_half}] <= pulse;
end

//------------------------------------------------------------------------------ noise

wire [16:0] lfsr;
wire  [1:0] nf = s_half ? noise_freq[s_chip][3:2] : noise_freq[s_chip][1:0];
wire        noise_step = (&nf) ? pulse_noise[{s_chip, s_half}] : (div_tick[nf] & ~rst);
tetrium_mlab #(.AW(2), .DW(17)) ram_lfsr(.clk(clk_sys), .we(s_gen & noise_step), .waddr({s_chip, s_half}), .wdata({lfsr[0] ^ lfsr[2] ^ !lfsr, lfsr[16:1]}),
                                         .raddr({s_chip, s_half}), .rdata(lfsr));

//------------------------------------------------------------------------------ envelopes

wire        e_on = env[7];
wire        e_clock, e_new, e_stereo, e_phase;
wire  [2:0] e_shape;
wire  [3:0] e_cnt;
assign      {e_clock, e_new, e_stereo, e_shape, e_phase, e_cnt} = st_q[10:0];
wire  [3:0] e_mask  = {3'b000, env[4]};
wire  [4:0] e_load  = {env[5], env[0], env[3:1]};                        // {clock, stereo, shape}

reg  [10:0] e_next;
always @* begin
	e_next = {e_clock, e_new | e_data, e_stereo, e_shape, e_phase, e_cnt};
	if(rst | ~e_on) e_next = {e_load[4], 1'b0, e_load[3:0], 1'b0, 4'd0};
	else if(e_clock ? e_addr : pulse_env[{s_chip, s_half}]) begin      // from the internal or the external clock
		e_next[3:0] = e_cnt + env[4] + 1'd1;
		if(&(e_cnt | e_mask)) begin
			if(e_phase >= (e_shape[2:1] == 2)) begin
				if(~e_shape[0]) e_next[3:0] = 4'd15;
				if(e_new | e_shape[0]) begin                                   // one of the points where waiting data are taken
					e_next[10:4] = {e_load[4], 1'b0, e_load[3:0], 1'b0};
					if(e_new) e_next[3:0] = 4'd0;
				end
			end
			else e_next[4] = 1'b1;
		end
	end
end

// 0: silent, 1: loud, 2: falls, 3: rises
reg   [1:0] e_kind;
always @* begin
	case(e_shape)
		0: e_kind = 2'd0;
		1: e_kind = 2'd1;
		2, 3: e_kind = e_phase ? 2'd0 : 2'd2;
		4, 5: e_kind = e_phase ? 2'd2 : 2'd3;
		6, 7: e_kind = e_phase ? 2'd0 : 2'd3;
	endcase
end
wire  [3:0] e_level = ({4{e_kind[1]}} & e_cnt ^ {4{~e_kind[1] & e_kind[0] | e_kind == 2}}) & ~e_mask;

reg   [3:0] env_l, env_r;                                                // for the half's three voices, which follow
reg         env_on, noise;
always @(posedge clk_sys) if(s_gen) begin
	env_l  <= e_level;
	env_r  <= e_stereo ? (4'd15 & ~e_mask) - e_level : e_level;
	env_on <= e_on;
	noise  <= lfsr[0];
end

tetrium_mlab #(.AW(4), .DW(19)) ram_state(.clk(clk_sys), .we(1'b1), .waddr(slot), .wdata(s_gen ? {8'd0, e_next} : {count_next, tone_next}), .raddr(slot), .rdata(st_q));

//------------------------------------------------------------------------------ volumes and sum

wire       ton = tone;
wire       fe  = freq_en[s_chip][voice];
wire       ne  = noise_en[s_chip][voice];
wire [1:0] outmix = (fe & ne) ? {ton & ~noise, ton & noise} : {fe ? ton : (ne & noise), 1'b0};    // {full, half}
wire       ve  = (&s_n) & env_on;                                        // the third voice, through the envelope
wire [4:0] vm_l = {vol[3:1], vol[0] & ~ve, 1'b0} >> outmix[0];
wire [4:0] vm_r = {vol[7:5], vol[4] & ~ve, 1'b0} >> outmix[0];
wire       on  = ~s_gen & ctrl[s_chip][0] & (ve ? ~outmix[1] : |outmix);

(* multstyle = "dsp" *) wire [9:0] amp_l = vm_l * (ve ? {1'b0, env_l} : 5'd16);
(* multstyle = "dsp" *) wire [9:0] amp_r = vm_r * (ve ? {1'b0, env_r} : 5'd16);

reg  [12:0] sum_l, sum_r;
(* multstyle = "dsp" *) wire [19:0] all_l = sum_l * 7'd91;
(* multstyle = "dsp" *) wire [19:0] all_r = sum_r * 7'd91;
always @(posedge clk_sys) begin
	if(slot == 0) begin                                                   // (voices begin in place 1)
		out_l <= all_l[18:10];
		out_r <= all_r[18:10];
	end
	sum_l <= (slot == 0) ? 13'd0 : sum_l + (on ? amp_l[8:0] : 9'd0);
	sum_r <= (slot == 0) ? 13'd0 : sum_r + (on ? amp_r[8:0] : 9'd0);
end

endmodule
