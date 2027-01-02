/*
 * Copyright (c) 2014, Aleksander Osman
 * All rights reserved.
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

module rtc(
	input             clk,
	input             rst_n,

	output reg        irq,

	//io slave
	input             io_address,
	input             io_read,
	output reg  [7:0] io_readdata,
	input             io_write,
	input       [7:0] io_writedata,

	input       [5:0] bootcfg,

	//mgmt slave
	/*
	128.[26:0]: cycles in second
	129.[12:0]: cycles in 122.07031 us
	*/
	input       [7:0] mgmt_address,
	input             mgmt_write,
	input       [7:0] mgmt_writedata,

	input      [27:0] clock_rate
);

reg [27:0] clk_rate;
always @(posedge clk) clk_rate <= clock_rate;

wire ce_800hz, ce_8192hz;
rate_ce rate_800 (.clk(clk), .restart(1'b0), .inc(28'd800),  .rate(clk_rate), .ce(ce_800hz));
rate_ce rate_8192(.clk(clk), .restart(1'b0), .inc(28'd8192), .rate(clk_rate), .ce(ce_8192hz));

//------------------------------------------------------------------------------

reg io_read_last;
always @(posedge clk) begin if(rst_n == 1'b0) io_read_last <= 1'b0; else if(io_read_last) io_read_last <= 1'b0; else io_read_last <= io_read; end 
wire io_read_valid = io_read && io_read_last == 1'b0;

//------------------------------------------------------------------------------ io read

wire [7:0] io_readdata_next =
    (io_address == 1'b0)   ? 8'hFF :
    (ram_address == 7'h0A) ? { sec_state == SEC_UPDATE_IN_PROGRESS || sec_state == SEC_SECOND_START || busy, divider, periodic_rate } :
    (ram_address == 7'h0B) ? { crb_freeze, crb_int_periodic_ena, crb_int_alarm_ena, crb_int_update_ena,
                               1'b0, crb_binarymode, crb_24hour, crb_daylightsaving } :
    (ram_address == 7'h0C) ? { irq, periodic_interrupt, alarm_interrupt, update_interrupt, 4'd0 } :
    (ram_address == 7'h0D) ? 8'h80 :
    (ram_address == 7'h38) ? {2'b00, bootcfg[5:4], 4'h1} :
    (ram_address == 7'h3D) ? {2'b00, bootcfg[3:2], 2'b00, bootcfg[1:0]} :
                             ram_q;

always @(posedge clk) io_readdata <= io_readdata_next;

//------------------------------------------------------------------------------ irq

wire interrupt_start = irq == 1'b0 && (
    (crb_int_periodic_ena && periodic_interrupt) ||
    (crb_int_alarm_ena    && alarm_interrupt) ||
    (crb_int_update_ena   && update_interrupt) );

always @(posedge clk) begin
    if(rst_n == 1'b0)                                                       irq <= 1'b0;
    else if(io_read_valid && io_address == 1'b1 && ram_address == 7'h0C)    irq <= 1'b0;
    else if(interrupt_start)                                                irq <= 1'b1;
end

//------------------------------------------------------------------------------ once per second state machine

localparam [2:0] SEC_UPDATE_START       = 3'd0;
localparam [2:0] SEC_UPDATE_IN_PROGRESS = 3'd1;
localparam [2:0] SEC_SECOND_START       = 3'd2;
localparam [2:0] SEC_SECOND_IN_PROGRESS = 3'd3;
localparam [2:0] SEC_STOPPED            = 3'd4;

reg [2:0] sec_state;

always @(posedge clk) begin
    if(rst_n == 1'b0)                                                sec_state <= SEC_UPDATE_START;
    
    else if(crb_freeze || divider[2:1] == 2'b11)                     sec_state <= SEC_STOPPED;
    else if(sec_state == SEC_STOPPED)                                sec_state <= SEC_UPDATE_START;
    
    else if(sec_state == SEC_UPDATE_START)                           sec_state <= SEC_UPDATE_IN_PROGRESS;
    else if(sec_state == SEC_UPDATE_IN_PROGRESS && !sec_timeout)     sec_state <= SEC_SECOND_START;
    else if(sec_state == SEC_SECOND_START)                           sec_state <= SEC_SECOND_IN_PROGRESS;
    else if(sec_state == SEC_SECOND_IN_PROGRESS && sec_timeout == 1) sec_state <= SEC_UPDATE_START;
end

reg [10:0] sec_timeout;
always @(posedge clk) begin
    if(rst_n == 1'b0)                               sec_timeout <= 4;
    else if(crb_freeze || divider[2:1] == 2'b11)    sec_timeout <= 4;
    else if(!sec_timeout)                           sec_timeout <= 799;
    else if(ce_800hz)                               sec_timeout <= sec_timeout - 1'd1;
end

reg update_interrupt;
always @(posedge clk) begin
    if(rst_n == 1'b0)                                                       update_interrupt <= 1'b0;
    else if(io_read_valid && io_address == 1'b1 && ram_address == 7'h0C)    update_interrupt <= 1'b0;
    else if(sec_done)                                                       update_interrupt <= 1'b1;
end

//------------------------------------------------------------------------------

// The clock, its alarm and the century are bytes of the RAM. Once a second the steps below go through them, two clocks
// each: read a byte, then write its next value. "Update in progress" stays set until they are done. A write from the CPU or
// the host in between makes the step at work start again, so a step always works on what is in the RAM.

localparam [3:0] ST_SUNDAY = 4'd0, ST_MONTHS = 4'd1, ST_LEAP = 4'd2,  ST_LATE = 4'd3,     // what hour and day depend on
                 ST_SEC    = 4'd4, ST_MIN    = 4'd6, ST_HOUR = 4'd8,                      // (the step after each: its alarm)
                 ST_DOW    = 4'd10, ST_DAY   = 4'd11, ST_MONTH = 4'd12, ST_YEAR = 4'd13, ST_CENTURY = 4'd14, ST_DONE = 4'd15;

reg        busy = 1'b0;
reg  [3:0] step;
reg        got;                                   // time_q is this step's byte
reg        carry, alarm_hit;
reg        sunday, april, october, short_month, february, leap_year, late_day;
reg  [7:0] now;                                   // the value just written, for the alarm

reg  [5:0] step_address;
reg  [7:0] limit;                                 // the byte's last value
wire       bcd = ~crb_binarymode;

always @* begin
    case(step)
        ST_SUNDAY, ST_DOW:    step_address = 6'h06;
        ST_MONTHS, ST_MONTH:  step_address = 6'h08;
        ST_LEAP,   ST_YEAR:   step_address = 6'h09;
        ST_LATE,   ST_DAY:    step_address = 6'h07;
        ST_CENTURY, ST_DONE:  step_address = 6'h32;
        default:              step_address = {3'd0, step[2:0] ^ 3'd4};      // 0 to 5
    endcase
    case(step)
        ST_LATE:              limit = october ? (bcd ? 8'h25 : 8'd25) : (bcd ? 8'h24 : 8'd24);
        ST_HOUR:              limit = crb_24hour ? (bcd ? 8'h23 : 8'd23) : (bcd ? 8'h12 : 8'd12);
        ST_DOW:               limit = 8'd7;
        ST_DAY:               limit = february ? (bcd ? 8'h28 : 8'd28) | leap_year : (bcd ? 8'h30 : 8'd30) | {7'd0, ~short_month};
        ST_MONTH:             limit = bcd ? 8'h12 : 8'd12;
        ST_YEAR, ST_CENTURY:  limit = bcd ? 8'h99 : 8'd99;
        default:              limit = bcd ? 8'h59 : 8'd59;
    endcase
end

wire [7:0] time_q;
wire       half_day = step == ST_HOUR && ~crb_24hour;                         // bit 7: PM
wire       last     = {time_q[7] & ~half_day, time_q[6:0]} >= limit;
wire       dst      = step == ST_HOUR && crb_daylightsaving && sunday && late_day && (april || october) && time_q == 8'd1;

wire [7:0] time_next =
    dst                                          ? {6'd0, april, 1'b1} :
    half_day && last                             ? {~time_q[7], 7'd1} :
    last                                         ? {7'd0, step == ST_DOW || step == ST_DAY || step == ST_MONTH} :
    bcd && step != ST_DOW && time_q[3:0] >= 4'd9 ? {time_q[7:4] + 4'd1, 4'd0} :
                                                   time_q + 8'd1;

wire io_ram_write   = io_write && io_address == 1'b1;
wire mgmt_ram_write = mgmt_write && mgmt_address[7] == 1'b0;
wire step_end       = busy && got && ~io_ram_write && ~mgmt_ram_write;
wire is_alarm       = step == ST_SEC + 1'd1 || step == ST_MIN + 1'd1 || step == ST_HOUR + 1'd1;
wire step_write     = step_end && carry && step >= ST_SEC && ~is_alarm && step != ST_DONE;
wire sec_done       = step_end && step == ST_DONE;

always @(posedge clk) begin
    got <= busy && ~got && ~io_ram_write && ~mgmt_ram_write;

    if(~busy) begin
        busy      <= sec_state == SEC_SECOND_START;
        step      <= ST_SUNDAY;
        carry     <= 1'b1;
        alarm_hit <= 1'b1;
    end
    else if(step_end) begin
        step <= step + 1'd1;
        if(step == ST_DONE) busy <= 1'b0;
        if(~is_alarm) now <= carry ? time_next : time_q;
        else if(time_q[7:6] != 2'b11 && time_q != now) alarm_hit <= 1'b0;

        case(step)
            ST_SUNDAY: sunday <= time_q == 8'd1;
            ST_MONTHS: begin
                april       <= time_q == 8'd4;
                october     <= time_q == (bcd ? 8'h10 : 8'd10);
                february    <= time_q == 8'd2;
                short_month <= time_q == 8'd4 || time_q == 8'd6 || time_q == 8'd9 || time_q == (bcd ? 8'h11 : 8'd11);
            end
            ST_LEAP:   leap_year <= time_q[0] == 1'b0 && time_q[1] == (bcd & time_q[4]);      // simplified
            ST_LATE:   late_day  <= last;
            ST_SEC, ST_MIN, ST_DAY, ST_MONTH, ST_YEAR:
                       carry <= carry && last;
            ST_HOUR:   carry <= carry && last && ~(half_day && ~time_q[7]);
            default: ;
        endcase
    end
end

reg alarm_interrupt;
always @(posedge clk) begin
    if(rst_n == 1'b0)                                                   alarm_interrupt <= 1'b0;
    else if(io_read_valid && io_address == 1'b1 && ram_address == 7'h0C)alarm_interrupt <= 1'b0;
    else if(sec_done && alarm_hit)                                      alarm_interrupt <= 1'b1;
end

//------------------------------------------------------------------------------

/*
crb_freeze 1: no update, no alarm
*/

reg crb_freeze;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0B)                             crb_freeze <= mgmt_writedata[7];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0B)     crb_freeze <= io_writedata[7];
end

reg crb_int_periodic_ena;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0B)                             crb_int_periodic_ena <= mgmt_writedata[6];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0B)     crb_int_periodic_ena <= io_writedata[6];
end

reg crb_int_alarm_ena;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0B)                             crb_int_alarm_ena <= mgmt_writedata[5];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0B)     crb_int_alarm_ena <= io_writedata[5];
end

reg crb_int_update_ena;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0B)                             crb_int_update_ena <= ~(mgmt_writedata[7]) & mgmt_writedata[4];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0B)     crb_int_update_ena <= ~(io_writedata[7]) & io_writedata[4];
end

reg crb_binarymode;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0B)                             crb_binarymode <= mgmt_writedata[2];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0B)     crb_binarymode <= io_writedata[2];
end

reg crb_24hour;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0B)                             crb_24hour <= mgmt_writedata[1];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0B)     crb_24hour <= io_writedata[1];
end

reg crb_daylightsaving;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0B)                             crb_daylightsaving <= mgmt_writedata[0];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0B)     crb_daylightsaving <= io_writedata[0]; 
end

//------------------------------------------------------------------------------

/*
divider 00x : no periodic
divider 11x : no update, no alarm
*/

reg [2:0] divider;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0A)                             divider <= mgmt_writedata[6:4];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0A)     divider <= io_writedata[6:4];
end

reg [3:0] periodic_rate;
always @(posedge clk) begin
    if(mgmt_write && mgmt_address == 8'h0A)                             periodic_rate <= mgmt_writedata[3:0];
    else if(io_write && io_address == 1'b1 && ram_address == 7'h0A)     periodic_rate <= io_writedata[3:0];
end

wire periodic_enabled = divider[2:1] != 2'b00 && periodic_rate != 4'd0;
wire periodic_start   = periodic_enabled && (
                            (ce_8192hz && periodic_major == 13'd0) ||
                            (ce_8192hz && periodic_major == 13'd1));

wire [12:0] periodic_major_initial = {
    periodic_rate == 4'd15, periodic_rate == 4'd14, periodic_rate == 4'd13, periodic_rate == 4'd12,
    periodic_rate == 4'd11, periodic_rate == 4'd10, periodic_rate == 4'd9 || periodic_rate == 4'd2,  periodic_rate == 4'd8 || periodic_rate == 4'd1,  
    periodic_rate == 4'd7,  periodic_rate == 4'd6,  periodic_rate == 4'd5,  periodic_rate == 4'd4,
    periodic_rate == 4'd3 };

reg [12:0] periodic_major;
always @(posedge clk) begin
    if(rst_n == 1'b0)                                         periodic_major <= 13'd0;
    else if(~periodic_enabled)                                periodic_major <= 13'd0;
    else if(periodic_start)                                   periodic_major <= periodic_major_initial;
    else if(periodic_enabled && periodic_major && ce_8192hz) periodic_major <= periodic_major - 13'd1;
end

reg periodic_interrupt;
always @(posedge clk) begin
    if(rst_n == 1'b0)                                                    periodic_interrupt <= 1'b0;
    else if(io_read_valid && io_address == 1'b1 && ram_address == 7'h0C) periodic_interrupt <= 1'b0;
    else if(periodic_enabled && ce_8192hz && periodic_major == 13'd1)    periodic_interrupt <= 1'b1;
end

//------------------------------------------------------------------------------

reg [6:0] ram_address;
always @(posedge clk) begin
    if(rst_n == 1'b0)                       ram_address <= 7'd0;
    else if(io_write && io_address == 1'b0) ram_address <= io_writedata[6:0];
end

//------------------------------------------------------------------------------

// one side for the CPU, one for the host and the steps above
reg  [7:0] ram[0:127];
reg  [7:0] ram_q, host_q;
assign     time_q = host_q;

wire [6:0] index    = (io_write && io_address == 1'b0)? io_writedata[6:0] : ram_address;
wire [6:0] io_ram   = index == 7'h37 ? 7'h32 : index;            // the century has two addresses
wire [7:0] host_data= mgmt_ram_write ? mgmt_writedata : time_next;
wire [6:0] host_ram = mgmt_ram_write ? mgmt_address[6:0] : {1'b0, step_address};

always @(posedge clk) begin
    if(io_ram_write) begin
        ram[io_ram] <= io_writedata;
        ram_q       <= io_writedata;
    end
    else ram_q <= ram[io_ram];
end

always @(posedge clk) begin
    if(mgmt_ram_write || step_write) begin
        ram[host_ram] <= host_data;
        host_q        <= host_data;
    end
    else host_q <= ram[host_ram];
end

//------------------------------------------------------------------------------

endmodule
