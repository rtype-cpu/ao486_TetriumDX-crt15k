// Quake drawing unit + DDR3 arbiter on their own; the C++ side plays the CPU, its memory traffic and the DDR3
module tb_top (
    input  logic clk, reset, en, cpu_we,
    input  logic [28:0] cpu_addr, input logic [7:0] cpu_be, input logic [63:0] cpu_data,
    output logic busy, snp_v, output logic [27:7] snp_a, input logic snp_rdy,
    input  logic c_rd, c_we, input logic [24:0] c_addr, input logic [7:0] c_burst, input logic [63:0] c_din, input logic [7:0] c_be,
    output logic c_busy, c_valid,
    output logic m_rd, m_we, output logic [24:0] m_addr, output logic [7:0] m_burst, output logic [63:0] m_din, output logic [7:0] m_be,
    input  logic m_busy, m_valid, input logic [63:0] m_data);
  logic u_req, u_we, u_more, u_ack, u_valid; logic [24:0] u_addr; logic [7:0] u_burst, u_be; logic [63:0] u_din;
  quake_draw dut (.*, .u_data(m_data));
  quake_ddr_arb arb (.*);
endmodule
