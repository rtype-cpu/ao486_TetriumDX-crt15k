// drawing unit + DDR3 arbiter on their own; the C++ side plays the CPU, ram_direct's DDR3
// port, the DDR3 and the VGA planes
module tb_top (
    input  logic clk, sys_ce, reset, en, cpu_we,
    input  logic [28:0] cpu_addr, input logic [7:0] cpu_be, input logic [63:0] cpu_data,
    output logic hold, busy,
    input  logic c_rd, c_we, input logic [24:0] c_addr, input logic [7:0] c_burst,
    output logic c_busy, c_valid,
    output logic m_rd, m_we, output logic [24:0] m_addr, output logic [7:0] m_burst,
    input  logic m_busy, m_valid, input logic [63:0] m_data,
    output logic vga_we, output logic [15:0] vga_addr, output logic [31:0] vga_data,
    output logic [3:0] vga_mask, input logic vga_ready);
  logic rd_req, rd_ack, rd_valid; logic [24:0] rd_addr;
  doom_draw dut (.*, .rd_data(m_data));
  doom_ddr_arb arb (.*, .u_req(rd_req), .u_addr(rd_addr), .u_ack(rd_ack), .u_valid(rd_valid));
endmodule
