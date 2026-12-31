// No L2: the CPU's 64-bit memory port straight to DDR3, in place of l2_cache (same ports).
// Every request is one registered DDR3 Avalon request: reads with the CPU's burst count (a
// 128-byte line fill = 16 beats, the data passed to the CPU as it comes), writes one beat
// each, back to back. DISABLE (ao486's L2 off) has nothing to turn off and is ignored. Kept
// from l2_cache: the VGA byte bus FSM (A0000-BFFFF unless VGA_FB_EN, then the framebuffer
// segments in DDR3), ROM write protection (C0000-FFFFF, the shared-folder window CE000-CFFFF
// writable once enabled), reads above the RAM return 0.
// CPU_IDLE / CPU_BUSY: a request is taken when CPU_IDLE and not CPU_BUSY.
// Line fills (reads of LW words; nothing is prefetched or buffered here) come critical word
// first: a fill whose address is not the line's first word wraps around the line, as two DDR3
// reads (the requested word to the line's end, then the line's start), the second one
// requested right after the first.
// Clocks: CLK is the CPU clock (DDR3 port and CPU side); the VGA byte bus goes to the system
// clock domain (CLK / 2, rising edges aligned): SYS_CE is high in the CLK cycles that end with
// a system clock edge, and the VGA states step only at those edges, so VGA_RD / VGA_WE /
// VGA_ADDR / VGA_DOUT hold for whole system clock cycles and VGA_DIN is sampled at its edges.
`ifndef RD_LW
`define RD_LW 16
`endif
module ram_direct #(parameter ADDRBITS = 24,
                    parameter LW = `RD_LW)     // 64-bit words per CPU cache line (8: 64 bytes, 16: 128 bytes;
                               // Tetrium's LINE_B / 8)
(
	input         CLK,
	input         SYS_CE,
	input         RESET,

	input         DISABLE,
	input         HOLD,          // take no request (the drawing unit's queue is full)
	input         VGA_SYNC,      // take no request while VGA writes wait (drawing unit on: its order with the CPU's)
	output        VGA_PEND,      // VGA writes wait or run

	input  [28:0] CPU_ADDR,
	input  [63:0] CPU_DIN,
	output [63:0] CPU_DOUT,
	output        CPU_DOUT_READY,
	input   [7:0] CPU_BE,
	output        CPU_IDLE,
	input   [4:0] CPU_BURSTCNT,
	output        CPU_BUSY,
	input         CPU_RD,
	input         CPU_WE,

	output [ADDRBITS:0] DDRAM_ADDR,
	output [63:0] DDRAM_DIN,
	input  [63:0] DDRAM_DOUT,
	input         DDRAM_DOUT_READY,
	output  [7:0] DDRAM_BE,
	output  [7:0] DDRAM_BURSTCNT,
	input         DDRAM_BUSY,
	output        DDRAM_RD,
	output        DDRAM_WE,

	output [16:0] VGA_ADDR,
	input   [7:0] VGA_DIN,
	output  [7:0] VGA_DOUT,
	input   [2:0] VGA_MODE,
	output        VGA_RD,
	output        VGA_WE,
	input         VGA_WOK,       // chain-4 mode with plain writes (mode 13h): a CPU write goes to all four planes at once
	output        VGA_WWE,       // ... its byte enables and data (VGA_ADDR: the first byte's)
	output  [3:0] VGA_WBE,
	output [31:0] VGA_WDATA,

	input   [5:0] VGA_WR_SEG,
	input   [5:0] VGA_RD_SEG,
	input         VGA_FB_EN,

	input         uma_ram
);

localparam [3:0]
	IDLE          = 1,
	FAKEREAD      = 3,     // above the RAM: zeros, one beat per cycle
	RAMREAD       = 4,     // DDR3 read in flight
	VGARD         = 5;     // CPU read of VGA memory (the VGA side below does it)

// VGA side: CPU writes wait in a queue and go to the VGA one by one, while DDR3 requests go on.
// A VGA read starts when the queue is empty; I/O waits for that too (VGA_PEND, tetrium_ao486).
localparam [2:0]
	VIDLE         = 0,
	VGAREAD       = 1,
	VGAWAIT       = 2,
	VGAWRITE      = 3,
	VGAWIDE       = 4;

reg   [3:0] state;
reg   [2:0] vstate;

reg  [ADDRBITS:0] ram_addr;
reg   [7:0] ram_burstcnt;
reg         ram_rd;
reg         ram_we;
reg  [63:0] ram_din;
reg   [7:0] ram_be;
reg   [4:0] burst_left;
reg         wp_pend;       // wrapped fill: the line's start still to request ...
reg   [3:0] wp_cnt;        // ... words
localparam LWB = $clog2(LW);

reg         shr_rgn_en;

reg         vga_ram;       // CPU_DOUT from the VGA / zero path
reg         vga_rdy;
reg  [31:0] vga_data;
reg  [31:0] vga_data_r;
reg   [3:0] vga_be;
reg   [2:0] vga_bcnt;
reg   [1:0] vga_ba;
reg         vga_wr;
reg         vga_re;
reg         vga_wide;
reg  [14:0] vga_wa;
reg         vrd_req;       // VGA read asked for
reg   [4:0] vrd_left, vrd_n;
reg  [14:0] vrd_a;
reg   [3:0] vrd_be;
reg         vrd_v, vrd_last;   // a dword read, the last one
reg  [31:0] vrd_q;
reg   [1:0] vga_mask;
reg   [1:0] vga_cmp;
reg  [31:0] vga_next_data;
reg   [3:0] vga_next_be;

// the write queue: {dword address, byte enables, data} in LUT RAM
localparam VQA = 4;
reg  [VQA-1:0] vq_wp, vq_rp;
reg  [VQA:0]   vq_n;
reg            vq_full;
wire           vq_push, vq_pop, vrd_ack;
wire    [50:0] vq_q;
wire    [14:0] vq_a  = vq_q[50:36];
wire     [3:0] vq_be = vq_q[35:32];
wire    [31:0] vq_d  = vq_q[31:0];
reg            vga_pend;
assign VGA_PEND = vga_pend;

assign DDRAM_BURSTCNT = ram_burstcnt;
assign DDRAM_ADDR     = ram_addr;
assign DDRAM_RD       = ram_rd;
assign DDRAM_DIN      = ram_din;
assign DDRAM_BE       = ram_be;
assign DDRAM_WE       = ram_we;

// the DDR3 request register is empty or handed over at this edge
wire out_free = ~(ram_rd | ram_we) | ~DDRAM_BUSY;
wire take     = (state == IDLE) & out_free & ~HOLD & ~(vq_full | (VGA_SYNC & vga_pend));

assign CPU_IDLE       = (state == IDLE);
assign CPU_BUSY       = ~take;
assign CPU_DOUT       = vga_ram ? {vga_data_r, vga_data_r} : DDRAM_DOUT;
assign CPU_DOUT_READY = vga_rdy | ((state == RAMREAD) & DDRAM_DOUT_READY);

assign VGA_DOUT       = vga_data[7:0];
assign VGA_WE         = vga_wr & vga_be[0];
assign VGA_RD         = vga_re & vga_be[0];
assign VGA_ADDR       = {vga_wa, vga_ba};
assign VGA_WWE        = vga_wide;
assign VGA_WBE        = vga_next_be;
assign VGA_WDATA      = vga_next_data;

always @(posedge CLK) begin
	case (VGA_MODE)
		3'b100:  begin vga_mask <= 2'b00; vga_cmp <= 2'b00; end   // 128K
		3'b101:  begin vga_mask <= 2'b10; vga_cmp <= 2'b00; end   // lower 64K
		3'b110:  begin vga_mask <= 2'b11; vga_cmp <= 2'b10; end   // 3rd 32K
		3'b111:  begin vga_mask <= 2'b11; vga_cmp <= 2'b11; end   // top 32K
		default: begin vga_mask <= 2'b00; vga_cmp <= 2'b11; end   // VGA RAM disabled
	endcase
end

wire        hi32     = ~|CPU_BE[3:0];
wire [29:0] CPU_A32  = {CPU_ADDR, hi32};
wire [31:0] CPU_D32  = hi32 ? CPU_DIN[63:32] : CPU_DIN[31:0];
wire  [3:0] CPU_BE32 = hi32 ? CPU_BE[7:4] : CPU_BE[3:0];

wire ram_rgn = !CPU_A32[29:ADDRBITS+2];                                                       // below 256MB
wire rom_rgn = uma_ram ? (CPU_A32[ADDRBITS+1:14] == 'hC) || (CPU_A32[ADDRBITS+1:14] == 'hF)  // C0000-CFFFF, F0000-FFFFF
                       : (CPU_A32[ADDRBITS+1:16] == 'h3);                                     // C0000-FFFFF
wire vga_rgn = (CPU_A32[ADDRBITS+1:15] == 'h5)  && ((CPU_A32[14:13] & vga_mask) == vga_cmp); // A0000-BFFFF (by VGA_MODE)
wire shr_rgn = (CPU_A32[ADDRBITS+1:11] == 'h67) && shr_rgn_en;                                // CE000-CFFFF (shared folder)

always @(posedge CLK) begin
	vga_rdy <= 1'b0;

	if (RESET) begin
		state      <= IDLE;
		ram_rd     <= 1'b0;
		ram_we     <= 1'b0;
		vrd_req    <= 1'b0;
		vga_ram    <= 1'b0;
		shr_rgn_en <= 1'b0;
		wp_pend    <= 1'b0;
	end
	else begin
		if (~DDRAM_BUSY) begin
			ram_rd <= 1'b0;
			ram_we <= 1'b0;
		end

		if (take && CPU_WE && (CPU_A32 == 'h33800) && (CPU_D32[15:0] == 'hA345)) shr_rgn_en <= 1'b1;

		case (state)
			IDLE:
				begin
					if (take) begin
						ram_addr      <= CPU_ADDR[ADDRBITS:0];
						ram_burstcnt  <= {3'd0, CPU_BURSTCNT};
						burst_left    <= CPU_BURSTCNT;
						ram_din       <= CPU_DIN;
						ram_be        <= CPU_BE;

						if (CPU_RD) begin
							if (~ram_rgn) begin
								vga_ram    <= 1'b1;
								vga_data_r <= 32'd0;
								state      <= FAKEREAD;
							end
							else if (vga_rgn & ~VGA_FB_EN) begin
								vga_ram  <= 1'b1;
								vrd_req  <= 1'b1;
								vrd_left <= CPU_BURSTCNT;
								vrd_a    <= CPU_A32[14:0];
								vrd_be   <= CPU_BE32;
								state    <= VGARD;
							end
							else begin
								vga_ram <= 1'b0;
								ram_rd  <= 1'b1;
								state   <= RAMREAD;
								if (vga_rgn) ram_addr[24:13] <= {6'b111110, VGA_RD_SEG};
								if (CPU_BURSTCNT == LW && |CPU_ADDR[LWB-1:0]) begin
									ram_burstcnt <= LW - CPU_ADDR[LWB-1:0];
									wp_pend      <= 1'b1;
									wp_cnt       <= CPU_ADDR[LWB-1:0];
								end
							end
						end
						else if (CPU_WE & (~rom_rgn | shr_rgn) & ram_rgn) begin
							if (~(vga_rgn & ~VGA_FB_EN)) begin       // (else into the queue: vq_push)
								ram_we <= 1'b1;
								if (vga_rgn) ram_addr[24:13] <= {6'b111110, VGA_WR_SEG};
							end
						end
					end
				end

			RAMREAD:
				begin
					if (wp_pend && ram_rd && ~DDRAM_BUSY) begin
						ram_rd       <= 1'b1;
						ram_addr     <= {ram_addr[ADDRBITS:LWB], {LWB{1'b0}}};
						ram_burstcnt <= wp_cnt;
						wp_pend      <= 1'b0;
					end
					if (DDRAM_DOUT_READY) begin
						burst_left <= burst_left - 1'd1;
						if (burst_left == 5'd1) state <= IDLE;
					end
				end

			FAKEREAD:
				begin
					vga_rdy    <= 1'b1;
					burst_left <= burst_left - 1'd1;
					if (burst_left == 5'd1) state <= IDLE;
				end

			VGARD:
				begin
					if (vrd_ack) vrd_req <= 1'b0;
					vga_rdy <= vrd_v;
					if (vrd_v) vga_data_r <= vrd_q;
					if (vrd_v & vrd_last) state <= IDLE;
				end

			default: state <= IDLE;
		endcase
	end
end

assign vq_push = take & CPU_WE & ~rom_rgn & ram_rgn & vga_rgn & ~VGA_FB_EN;
assign vq_pop  = (vstate == VIDLE) & (vq_n != 0);
assign vrd_ack = (vstate == VIDLE) & (vq_n == 0) & vrd_req;
tetrium_lutram #(.AW(VQA), .DW(51)) u_vq (.clk(CLK), .clr(1'b0), .we(vq_push), .waddr(vq_wp),
	.wdata({CPU_A32[14:0], CPU_BE32, CPU_D32}), .raddr(vq_rp), .rdata(vq_q));
wire [VQA:0] vq_nn = vq_n + {{VQA{1'b0}}, vq_push} - {{VQA{1'b0}}, vq_pop};
wire   [1:0] vq_lo = vq_be[0] ? 2'd0 : vq_be[1] ? 2'd1 : vq_be[2] ? 2'd2 : 2'd3;   // first byte written

always @(posedge CLK) begin
	vrd_v <= 1'b0;
	if (RESET) begin
		vq_wp    <= 0;
		vq_rp    <= 0;
		vq_n     <= 0;
		vq_full  <= 1'b0;
		vga_pend <= 1'b0;
		vstate   <= VIDLE;
		vga_wr   <= 1'b0;
		vga_re   <= 1'b0;
		vga_wide <= 1'b0;
	end
	else begin
		if (vq_push) vq_wp <= vq_wp + 1'd1;
		if (vq_pop)  vq_rp <= vq_rp + 1'd1;
		vq_n     <= vq_nn;
		vq_full  <= vq_nn[VQA];
		vga_pend <= (vq_nn != 0) | vq_pop | ((vstate != VIDLE) & ~(SYS_CE & ((vstate == VGAWIDE) | ((vstate == VGAWRITE) & ~|vga_be[3:1]))));

		case (vstate)
			VIDLE:
				if (vq_n != 0) begin
					vga_wa        <= vq_a;
					vga_next_data <= vq_d;
					vga_next_be   <= vq_be;
					vga_ba        <= vq_lo;
					vga_be        <= vq_be >> vq_lo;
					vga_data      <= vq_d >> {vq_lo, 3'b000};
					vga_wide      <= VGA_WOK;
					vga_wr        <= ~VGA_WOK;
					vstate        <= VGA_WOK ? VGAWIDE : VGAWRITE;
				end
				else if (vrd_req) begin
					vga_wa   <= vrd_a;
					vga_be   <= vrd_be;
					vga_ba   <= 2'b00;
					vga_bcnt <= 3;
					vrd_n    <= vrd_left;
					vga_re   <= 1'b1;
					vstate   <= VGAWAIT;
				end

			VGAWAIT:
				if (SYS_CE) vstate <= VGAREAD;

			VGAREAD:
				if (SYS_CE) begin
					vga_bcnt <= vga_bcnt - 1'd1;
					vga_be   <= {1'b0, vga_be[3:1]};
					vga_ba   <= vga_ba + 1'd1;
					vga_data <= {VGA_DIN, vga_data[31:8]};
					vstate   <= VGAWAIT;
					if (!vga_bcnt) begin
						vrd_v    <= 1'b1;
						vrd_q    <= {VGA_DIN, vga_data[31:8]};
						vrd_last <= !(vrd_n > 1);
						if (vrd_n > 1) begin
							vga_wa   <= vga_wa + 1'd1;
							vga_ba   <= 2'b00;
							vga_bcnt <= 3;
							vga_be   <= 4'b1111;
							vrd_n    <= vrd_n - 1'd1;
						end
						else begin
							vga_re   <= 1'b0;
							vstate   <= VIDLE;
						end
					end
				end

			VGAWIDE:       // (held up to the next system clock edge, which writes it)
				if (SYS_CE) begin
					vga_wide <= 1'b0;
					vstate   <= VIDLE;
				end

			VGAWRITE:
				if (SYS_CE) begin
					vga_be   <= {1'b0, vga_be[3:1]};
					vga_ba   <= vga_ba + 1'd1;
					vga_data <= {8'h00, vga_data[31:8]};
					if (!vga_be[3:1]) begin
						vga_wr <= 1'b0;
						vstate <= VIDLE;
					end
				end

			default: vstate <= VIDLE;
		endcase
	end
end

endmodule
