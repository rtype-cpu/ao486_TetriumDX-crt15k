derive_pll_clocks
derive_clock_uncertainty

set clk_sys   {*|pll|pll_inst|altera_pll_i|*[0].*|divclk}
set clk_mpu   {*|pll|pll_inst|altera_pll_i|*[2].*|divclk}
set clk_audio {pll_audio|pll_audio_inst|altera_pll_i|*[0].*|divclk}
set clk_vga   {*|pll|pll_inst|altera_pll_i|*[4].*|divclk}
set clk_uart2 {*|pll|pll_inst|altera_pll_i|*[5].*|divclk}

set_false_path -from [get_clocks $clk_sys]   -to [get_clocks $clk_vga]
set_false_path -from [get_clocks $clk_vga]   -to [get_clocks $clk_sys]

set_false_path -from [get_clocks $clk_audio] -to [get_clocks $clk_sys]
set_false_path -from [get_clocks $clk_sys]   -to [get_clocks $clk_audio]

set_false_path -from [get_clocks $clk_sys]   -to [get_clocks $clk_uart2]
set_false_path -from [get_clocks $clk_uart2] -to [get_clocks $clk_sys]

set_false_path -from [get_clocks $clk_sys]   -to [get_clocks $clk_mpu]
set_false_path -from [get_clocks $clk_mpu]   -to [get_clocks $clk_sys]

set_multicycle_path -from {emu:emu|reset*} -setup 2
set_multicycle_path -from {emu:emu|reset*} -hold 1

# CPU (tetrium_exec / tetrium_mem): the D-cache's store hit check shares a tag read port with the
# late loads. A store never completes while a late load uses the port (x_tb_q) or in the cycle
# after it (checked in simulation), so the late load's address never sets the store's hit and way.
set tet_late {*tetrium_exec:u_exec|x_tb_q* *tetrium_exec:u_exec|ld_lin* *tetrium_exec:u_exec|ld_ppn*}
set tet_sthv {*tetrium_exec:u_exec|w_hlo* *tetrium_exec:u_exec|w_hhi* *tetrium_exec:u_exec|w_wlo* *tetrium_exec:u_exec|w_whi* *tetrium_exec:u_exec|w_wx*}
set_false_path -from [get_registers $tet_late] -to [get_registers $tet_sthv]

# CPU (one D-cache tag bank): a line-crossing store's first line is checked a cycle before its second and the result
# registered (sx_h / sx_w) only in cycles without a late load on the port (x_tb_q clear: the port compares the store's
# tag then), so the late load's address never sets them either.
set tet_lateadr {*tetrium_exec:u_exec|ld_lin* *tetrium_exec:u_exec|ld_ppn*}
set tet_sx {*tetrium_exec:u_exec|sx_h* *tetrium_exec:u_exec|sx_w*}
set_false_path -from [get_registers $tet_lateadr] -to [get_registers $tet_sx]

# HDMI scaler: its pixel shift register only stops during reset, and every line fills it anew
set_false_path -from {ascal|o_reset_na} -to {ascal|o_shift[*]}

# The fitter alone: the HDMI clock counts as a little tighter than it is, so that it gets its share of the good places
# on a nearly full chip (the timing report uses the true clock). 0 switches it off.
set over_hdmi 0.300
if {$::quartus(nameofexecutable) == "quartus_fit" && $over_hdmi > 0} {
  set hdmi_clk [get_clocks {pll_hdmi|pll_hdmi_inst|altera_pll_i|*[0].*|divclk}]
  set_clock_uncertainty -add -setup -from $hdmi_clk -to $hdmi_clk $over_hdmi
  set_clock_uncertainty -add -hold  -from $hdmi_clk -to $hdmi_clk 0.000
}
