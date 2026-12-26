set pll_out {sys_top|emu|pll|pll_inst|altera_pll_i|general[%d].gpll~PLL_OUTPUT_COUNTER|divclk}
if {[info exists ::TimeQuestInfo(nameofexecutable)] && $::TimeQuestInfo(nameofexecutable) eq "quartus_fit"} {
  set CK_SYS [get_clocks {sys_top|emu|pll|pll_inst|altera_pll_i|general[0].gpll~PLL_OUTPUT_COUNTER|divclk}]
  set_min_delay -from $CK_SYS -to [get_registers {*|tg68k:cpu|kk_*}] 0.3
  set_min_delay -from [get_registers {*|tg68k:cpu|kk_*}] -to $CK_SYS 0.3
  set_min_delay -from [get_registers {*|tg68k:cpu|TG68KdotC_Kernel:kernel|opcode_pc[*]}] -to $CK_SYS 0.3
}
set_false_path -hold -from [get_registers {*|tg68k:cpu|kk_din[*]}] -to [get_registers {*|tg68k:cpu|din_r[*]}]
set_false_path -hold -from [get_registers {*|tg68k:cpu|kb_*}] -to [get_registers {*|iici_mdu:mdu|q_*}]

# TG68KdotC_Kernel updates memaddr_delta_regb on clk_k (0, 40, ... ns).
# In tg68k.v the logical address enters cyc_la only under phi2. The
# tk ^ tk_q divider in MacIIci.sv selects the intervening clk_sys rising
# edge (20, 60, ... ns). Check setup from 0 to 20 ns and hold from the
# 20 ns capture to the next launch at 40 ns. Leave the fitter targeting
# the stricter coincident edges. Never relax the enable or divider.
if {![info exists ::TimeQuestInfo(nameofexecutable)] || $::TimeQuestInfo(nameofexecutable) ne "quartus_fit"} {
  set_multicycle_path -hold -end 1 \
    -from [get_registers {*|tg68k:cpu|TG68KdotC_Kernel:kernel|memaddr_delta_regb[*]}] \
    -to [get_registers {*|tg68k:cpu|cyc_la[*]}]
}

set fpu_apu  [get_keepers {*|se30_fpu_apu:apu|*}]
set fpu_p0   [get_keepers {*|se30_fpu_apu:apu|altsyncram:urom_rtl_0|* *|se30_fpu_apu:apu|altsyncram:entry_rtl_0|* *|se30_fpu_apu:apu|ua[*] *|se30_fpu_apu:apu|abort_l}]
set fpu_apu1 [remove_from_collection $fpu_apu $fpu_p0]
set_multicycle_path -setup -end 2 -from $fpu_apu1 -to $fpu_apu1
set_multicycle_path -hold  -end 1 -from $fpu_apu1 -to $fpu_apu1

# ----------------------------------------------------------------------------
# clk_vid: the RBV's video side and CLK_VIDEO, asynchronous to every other clock
# (every crossing is built for it: Gray-coded FIFO, handshakes, dual-clock CLUT).
# ----------------------------------------------------------------------------
set_clock_groups -asynchronous -group [get_clocks [format $pll_out 6]]
set_clock_groups -asynchronous -group [get_clocks {*|pll_psram|altera_pll_i|*|divclk}]
# Capture phase changes during calibration. The template checks placement
# of the pad registers separately after fitting.
set_false_path -from [get_clocks {*|pll_psram|altera_pll_i|*|counter[1].output_counter|divclk}]
