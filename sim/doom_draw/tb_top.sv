// drawing unit, step engine and DDR3 arbiter on their own; the C++ side plays the CPU, ram_direct's
// DDR3 port, the DDR3 and the VGA planes
module tb_top (
    input  logic clk, sys_ce, reset, en, cpu_we,
    input  logic [28:0] cpu_addr, input logic [7:0] cpu_be, input logic [63:0] cpu_data,
    output logic hold, busy, busy_cmd,
    input  logic c_rd, c_we, input logic [24:0] c_addr, input logic [7:0] c_burst,
    output logic c_busy, c_valid,
    output logic m_rd, m_we, output logic [24:0] m_addr, output logic [7:0] m_burst,
    output logic [63:0] m_din, output logic [7:0] m_be,
    input  logic m_busy, m_valid, input logic [63:0] m_data,
    output logic snp_v, output logic [27:7] snp_a, input logic snp_rdy,
    output logic e_busy,
    output logic vga_we, output logic [15:0] vga_addr, output logic [31:0] vga_data,
    output logic [3:0] vga_mask, input logic vga_ready);
  logic rd_req, rd_ack, rd_valid; logic [24:0] rd_addr;
  logic st_req, st_we, st_ack, st_valid; logic [24:0] st_addr; logic [31:0] st_wdata; logic [7:0] st_be;
  doom_draw dut (.*, .rd_data(m_data));
  assign e_busy = dut.e_busy;
  doom_ddr_arb arb (.*, .c_din(64'h0123456789ABCDEF), .c_be(8'hFF), .u_req(rd_req), .u_addr(rd_addr), .u_ack(rd_ack), .u_valid(rd_valid),
      .s_req(st_req), .s_we(st_we), .s_addr(st_addr), .s_din(st_wdata), .s_be(st_be), .s_ack(st_ack), .s_valid(st_valid));
endmodule
