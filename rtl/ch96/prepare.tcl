# Derive a local shell from the pinned template. Preserve the submodule and
# the DE10 project. The IIci has its own PLL and does not use rtl/pll.qip.
proc contents {path} {
    set f [open $path r]
    set data [read $f]
    close $f
    return $data
}
file mkdir generated_ch96
set shell [contents template/sys/sys_top.v]
# RGB888 at 640x480, RGB565 for upright 640x870 greyscale. This leaves
# 0x160000..0x1fffff in every 2 MiB slot for an indexed rotated frame.
set insert [string first "ascal \n" $shell]
if {$insert < 0} {error "template scaler instance missing"}
set shell "[string range $shell 0 [expr {$insert-1}]]wire iici_portrait;\n\t[string range $shell $insert end]"
if {![regsub {\.i_clk\s*\(clk_ihdmi\)} $shell {.format({1'b0,~iici_portrait}), .i_clk(clk_ihdmi)} shell] ||
    ![regsub {\.CLK_50M\(FPGA_CLK2_50\)} $shell {.IICI_PORTRAIT(iici_portrait), .CLK_50M(FPGA_CLK2_50)} shell]} {
    error "template scaler or emu port changed"
}
set out [open generated_ch96/sys_top.v w]
puts -nonewline $out $shell
close $out
set out [open generated_ch96/sys.qip w]
foreach line [split [contents template/sys/sys.qip] "\n"] {
    if {[string first "pll_q " $line] >= 0} {
        foreach pll {pll_hdmi pll_audio pll_cfg} {
            puts $out "set_global_assignment -name QIP_FILE template/sys/$pll.qip"
        }
    } elseif {[string first "sys_top.v" $line] >= 0} {
        puts $out $line
    } else {
        puts $out [string map [list {$::quartus(qip_path)} template/sys] $line]
    }
}
close $out
source template/sys/build_id.tcl
