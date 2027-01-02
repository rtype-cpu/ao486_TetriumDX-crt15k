/*
 * Copyright (c) 2014, Aleksander Osman
 * Copyright (C) 2017-2020 Alexey Melnikov
 * All rights reserved.
 * 
 * 
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 * 
 * * Redistributions of source code must retain the above copyright notice, this
 *   list of conditions and the following disclaimer.
 * 
 * * Redistributions in binary form must reproduce the above copyright notice,
 *   this list of conditions and the following disclaimer in the documentation
 *   and/or other materials provided with the distribution.
 * 
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
 * AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
 * IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
 * FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
 * DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
 * SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
 * CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
 * OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
 * OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 */

module dma
(
	input               clk,
	input               rst_n,


	input       [4:0]   io_address,
	input               io_read,
	output      [7:0]   io_readdata,
	input               io_write,
	input       [7:0]   io_writedata,

	input               io_master_cs, //0C0h - 0DFh for master DMA 
	input               io_slave_cs,  //000h - 00Fh for slave DMA
	input               io_page_cs,   //080h - 08Fh for DMA page    

	//master
	output reg  [23:0]  mem_address,
	output reg          mem_16bit,
	input               mem_waitrequest,
	output reg          mem_read,
	input               mem_readdatavalid,
	input      [15:0]   mem_readdata,
	output reg          mem_write,
	output reg [15:0]   mem_writedata,

	/// 8 bit channels
	
	input               dma_0_req,
	output              dma_0_ack,
	output              dma_0_tc,
	output      [7:0]   dma_0_readdata,
	input       [7:0]   dma_0_writedata,

	input               dma_1_req,
	output              dma_1_ack,
	output              dma_1_tc,
	output      [7:0]   dma_1_readdata,
	input       [7:0]   dma_1_writedata,

	input               dma_2_req,
	output              dma_2_ack,
	output              dma_2_tc,
	output      [7:0]   dma_2_readdata,
	input       [7:0]   dma_2_writedata,

	input               dma_3_req,
	output              dma_3_ack,
	output              dma_3_tc,
	output      [7:0]   dma_3_readdata,
	input       [7:0]   dma_3_writedata,

	/// 16 bit channels

	input               dma_5_req,
	output              dma_5_ack,
	output              dma_5_tc,
	output     [15:0]   dma_5_readdata,
	input      [15:0]   dma_5_writedata,

	input               dma_6_req,
	output              dma_6_ack,
	output              dma_6_tc,
	output     [15:0]   dma_6_readdata,
	input      [15:0]   dma_6_writedata,

	input               dma_7_req,
	output              dma_7_ack,
	output              dma_7_tc,
	output     [15:0]   dma_7_readdata,
	input      [15:0]   dma_7_writedata
);

wire master_read  = io_read  & io_master_cs;
wire master_write = io_write & io_master_cs;
wire slave_read   = io_read  & io_slave_cs;
wire slave_write  = io_write & io_slave_cs;
wire page_write   = io_write & io_page_cs;

assign io_readdata = io_master_cs ? mas_readdata : io_slave_cs ? sla_readdata : pag_readdata;

// One engine serves all eight channels, because only one of them is ever active: a state machine, an adder
// and the channels' addresses, counters and pages in LUT RAM in place of a copy of everything per channel.
// The RAMs have one read port and one write port, shared with the CPU's port accesses: those take one clock
// each and go first, the engine waits (states 1, 2 and 6, 7).
// Channel numbers: 0 to 3 the slave's (8 bits), 4 to 7 the master's (16 bits).

wire page_read  = io_read  & io_page_cs;
wire cpu_any = slave_read | slave_write | master_read | master_write | page_write | page_read;
reg  cpu_last;                // (and one clock more: a LUT RAM's word is read a clock after its write at the earliest)
always @(posedge clk) cpu_last <= cpu_any;
wire cs_any = cpu_any | cpu_last;

// the controllers' registers, as [master, slave]
wire [3:0] reg_address[2];
assign     reg_address[0] = io_address[3:0];
assign     reg_address[1] = io_address[4:1];
wire [1:0] reg_write = {master_write, slave_write};
wire [1:0] reg_read  = {master_read,  slave_read};

wire [3:0] reg_req[2];
assign     reg_req[0] = {dma_3_req, dma_2_req, dma_1_req, dma_0_req};
assign     reg_req[1] = {dma_7_req, dma_6_req, dma_5_req, 1'b0};

wire [1:0] ctl_reset;
reg  [1:0] flip_flop;
reg  [1:0] disabled;
reg  [3:0] mask[2];
reg  [3:0] pending[2];
reg  [3:0] terminated[2];
reg  [1:0] read_last;
wire [1:0] read_valid = reg_read & ~read_last;

//------------------------------------------------------------------------------ engine

localparam [3:0] S_IDLE = 4'd0, S_COUNT = 4'd1, S_ADDR = 4'd2, S_READ = 4'd3, S_DATA = 4'd4, S_WRITE = 4'd5,
                 S_VERIFY = 4'd6, S_DONE = 4'd7, S_NEXT_A = 4'd8, S_NEXT_C = 4'd9;

reg  [3:0] state;
reg  [2:0] ch;
reg        last;              // the counter was 0: this transfer is the last one
wire       update = state == S_DONE;
wire [3:0] ch_bit = 4'b0001 << ch[1:0];
wire [1:0] ctl    = {ch[2], ~ch[2]};
wire       tc     = update && last;

reg  [7:0] dec, auto;
reg  [1:0] transfer[8];

wire       sla_mute = disabled[0] | disabled[1] | mask[1][0];
wire       mas_mute = disabled[1];
wire [7:0] req      = {pending[1] & ~mask[1] & {{3{~mas_mute}}, 1'b0}, pending[0] & ~mask[0] & {4{~sla_mute}}};

reg        dma_read, dma_write;
always @(posedge clk) begin
	if(~rst_n) begin
		state     <= S_IDLE;
		dma_read  <= 0;
		dma_write <= 0;
	end
	else begin
		case(state)
			S_IDLE:
				begin
					ch <= req[0] ? 3'd0 : req[1] ? 3'd1 : req[2] ? 3'd2 : req[3] ? 3'd3 : req[5] ? 3'd5 : req[6] ? 3'd6 : 3'd7;
					if(req) state <= S_COUNT;
				end
			S_COUNT:
				if(~cs_any) state <= S_ADDR;
			S_ADDR:
				if(~cs_any) begin
					dma_read  <= transfer[ch] == 2;
					dma_write <= transfer[ch] == 1;
					state     <= (transfer[ch] == 2) ? S_READ : (transfer[ch] == 1) ? S_WRITE : S_VERIFY;
				end
			S_READ:
				if(~mem_waitrequest) begin
					dma_read <= 0;
					state    <= S_DATA;
				end
			S_DATA:
				if(mem_readdatavalid) state <= S_DONE;
			S_WRITE:
				if(~mem_waitrequest) begin
					dma_write <= 0;
					state     <= S_DONE;
				end
			S_VERIFY:
				state <= S_DONE;
			S_DONE:
				state <= S_NEXT_A;
			S_NEXT_A:
				if(~cs_any) state <= S_NEXT_C;
			default:
				if(~cs_any) state <= S_IDLE;
		endcase

		if(|(ctl_reset & ctl) && state < S_DONE) begin
			state     <= S_IDLE;
			dma_read  <= 0;
			dma_write <= 0;
		end
	end
end

// (held: a request stays up one clock longer than the engine's own, as the memory side expects)
always @(posedge clk) begin
	mem_read  <= dma_read;
	mem_write <= dma_write;
	mem_16bit <= ch[2];
end

reg ack;
always @(posedge clk) ack <= rst_n & ((state == S_DATA && mem_readdatavalid) || (state == S_WRITE && ~mem_waitrequest) || state == S_VERIFY);

reg [7:0] ch_tc;
always @(posedge clk) ch_tc <= {8{tc}} & {ch_bit & {4{ch[2]}}, ch_bit & {4{~ch[2]}}};

wire [7:0] ch_ack = {8{ack}} & {ch_bit & {4{ch[2]}}, ch_bit & {4{~ch[2]}}};
assign {dma_7_ack, dma_6_ack, dma_5_ack} = ch_ack[7:5];
assign {dma_3_ack, dma_2_ack, dma_1_ack, dma_0_ack} = ch_ack[3:0];
assign {dma_7_tc,  dma_6_tc,  dma_5_tc}  = ch_tc[7:5];
assign {dma_3_tc,  dma_2_tc,  dma_1_tc,  dma_0_tc}  = ch_tc[3:0];

// Data for the devices: valid with the acknowledge. Channel 7 (Gravis) reads its word later, so it has its own.
reg [15:0] ack_data, ack_data_7;
always @(posedge clk) if(state == S_DATA && mem_readdatavalid) begin
	if(&ch) ack_data_7 <= mem_readdata;
	else    ack_data   <= mem_readdata;
end

assign dma_0_readdata = ack_data[7:0];
assign dma_1_readdata = ack_data[7:0];
assign dma_2_readdata = ack_data[7:0];
assign dma_3_readdata = ack_data[7:0];
assign dma_5_readdata = ack_data;
assign dma_6_readdata = ack_data;
assign dma_7_readdata = ack_data_7;

always @(posedge clk) if(state == S_ADDR) begin
	case(ch)
		3'd0: mem_writedata <= dma_0_writedata;
		3'd1: mem_writedata <= dma_1_writedata;
		3'd2: mem_writedata <= dma_2_writedata;
		3'd3: mem_writedata <= dma_3_writedata;
		3'd5: mem_writedata <= dma_5_writedata;
		3'd6: mem_writedata <= dma_6_writedata;
		default: mem_writedata <= dma_7_writedata;
	endcase
end

//------------------------------------------------------------------------------ addresses and counters

// {channel, counter}; written by the CPU a byte at a time, both RAMs alike
reg  [3:0] clr;                         // (walks over the RAMs in reset, which clears them)
always @(posedge clk) clr <= rst_n ? 4'd0 : clr + 1'd1;

wire       cpu_sel  = master_write | slave_write | master_read | slave_read;
wire       cpu_m    = io_master_cs;
wire [3:0] cpu_a    = {cpu_m, cpu_m ? io_address[3:1] : io_address[2:0]};
wire       cpu_xr   = cpu_m ? ~io_address[4] : ~io_address[3];
wire       cpu_wr   = (master_write | slave_write) & cpu_xr;
wire       cpu_ff   = flip_flop[cpu_m];
wire [3:0] eng_a    = {ch, state == S_COUNT || state == S_NEXT_C};
wire [3:0] xr_a     = cpu_sel ? cpu_a : eng_a;

wire [15:0] cur_q, base_q;
wire        eng_wr  = (state == S_NEXT_A || state == S_NEXT_C) && ~cs_any;
wire [15:0] next_q  = cur_q + {{15{eng_a[0] | dec[ch]}}, 1'b1};
wire [15:0] eng_d   = (last && auto[ch]) ? base_q : next_q;
wire [15:0] xr_d    = ~rst_n ? 16'd0 : cpu_wr ? {2{io_writedata}} : eng_d;
wire [3:0]  xr_wa   = rst_n ? xr_a : clr;
wire        we_lo   = ~rst_n | (cpu_wr ? ~cpu_ff : eng_wr);
wire        we_hi   = ~rst_n | (cpu_wr ?  cpu_ff : eng_wr);

tetrium_mlab #(.AW(4), .DW(8)) cur_lo(.clk(clk), .we(we_lo), .waddr(xr_wa), .wdata(xr_d[7:0]),  .raddr(xr_a), .rdata(cur_q[7:0]));
tetrium_mlab #(.AW(4), .DW(8)) cur_hi(.clk(clk), .we(we_hi), .waddr(xr_wa), .wdata(xr_d[15:8]), .raddr(xr_a), .rdata(cur_q[15:8]));
tetrium_mlab #(.AW(4), .DW(8)) base_lo(.clk(clk), .we(~rst_n | (cpu_wr & ~cpu_ff)), .waddr(xr_wa), .wdata(xr_d[7:0]),  .raddr(eng_a), .rdata(base_q[7:0]));
tetrium_mlab #(.AW(4), .DW(8)) base_hi(.clk(clk), .we(~rst_n | (cpu_wr &  cpu_ff)), .waddr(xr_wa), .wdata(xr_d[15:8]), .raddr(eng_a), .rdata(base_q[15:8]));

always @(posedge clk) if(state == S_COUNT) last <= ~|cur_q;

//------------------------------------------------------------------------------ pages

// by port number; all ports without a channel are one register (port 80h's)
function [3:0] page_a(input [3:0] a);
	page_a = (a == 1 || a == 2 || a == 3 || a == 7 || a == 9 || a == 10 || a == 11 || a == 15) ? a : 4'd0;
endfunction

reg [3:0] ch_page;
always @* begin
	case(ch[1:0])
		2'd0: ch_page = {ch[2], 3'd7};
		2'd1: ch_page = {ch[2], 3'd3};
		2'd2: ch_page = {ch[2], 3'd1};
		2'd3: ch_page = {ch[2], 3'd2};
	endcase
end

wire [7:0] page_q;
tetrium_mlab #(.AW(4), .DW(8)) page(.clk(clk), .we(~rst_n | page_write), .waddr(rst_n ? page_a(io_address[3:0]) : clr), .wdata(rst_n ? io_writedata : 8'd0),
                     .raddr(page_read ? page_a(io_address[3:0]) : ch_page), .rdata(page_q));

reg [7:0] pag_readdata;
always @(posedge clk) if(page_read) pag_readdata <= page_q;

always @(posedge clk) if(state == S_ADDR) mem_address <= ch[2] ? {page_q[7:1], cur_q, 1'b0} : {page_q, cur_q};

//------------------------------------------------------------------------------ the controllers' registers

reg [7:0] ctl_readdata[2];
wire [7:0] mas_readdata = ctl_readdata[1];
wire [7:0] sla_readdata = ctl_readdata[0];

generate
	genvar i;
	for(i = 0; i < 2; i = i + 1) begin : c
		wire [3:0] address = reg_address[i];
		wire       write   = reg_write[i];
		wire [3:0] bits    = 4'b0001 << io_writedata[1:0];
		wire [3:0] tc_bits = ch_bit & {4{tc & ctl[i]}};

		assign ctl_reset[i] = write && address == 4'hD;

		always @(posedge clk) begin
			read_last[i] <= rst_n & reg_read[i] & ~read_last[i];

			if(read_valid[i]) ctl_readdata[i] <=
				(~address[3])     ? (cpu_ff ? cur_q[15:8] : cur_q[7:0]) :
				(address == 4'h8) ? {pending[i], terminated[i]} :
				(address == 4'hF) ? {4'hF, mask[i]} :
				                    8'd0; //temp reg

			if(~rst_n | ctl_reset[i]) begin
				flip_flop[i]  <= 0;
				disabled[i]   <= 0;
				pending[i]    <= 0;
				mask[i]       <= 4'hF;
				terminated[i] <= 0;
			end
			else begin
				if(write && address == 12)                       flip_flop[i] <= 0;
				else if((read_valid[i] || write) && ~address[3]) flip_flop[i] <= ~flip_flop[i];

				if(write && address == 4'h8) disabled[i] <= io_writedata[2];

				pending[i] <= (write && address == 9) ? (io_writedata[2] ? pending[i] | bits : pending[i] & ~bits) : reg_req[i];

				if(write && address == 4'hE)      mask[i] <= 4'h0;
				else if(write && address == 4'hF) mask[i] <= io_writedata[3:0];
				else if(write && address == 4'hA) mask[i] <= io_writedata[2] ? mask[i] | bits : mask[i] & ~bits;
				else                              mask[i] <= mask[i] | (tc_bits & ~auto[i*4 +:4]);

				terminated[i] <= (read_valid[i] && address == 4'h8) ? 4'd0 : terminated[i] | tc_bits;
			end
		end
	end

	for(i = 0; i < 8; i = i + 1) begin : m
		always @(posedge clk) begin
			if(~rst_n) {dec[i], auto[i], transfer[i]} <= 0;
			else if(reg_write[i/4] && reg_address[i/4] == 11 && io_writedata[1:0] == i%4) {dec[i], auto[i], transfer[i]} <= io_writedata[5:2];
		end
	end
endgenerate

endmodule
