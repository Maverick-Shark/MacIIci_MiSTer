project_open MacIIci_ch96 -revision MacIIci_ch96
create_timing_netlist
read_sdc
update_timing_netlist
set errors 0
set base "sys_top:sys_top|emu:emu"
proc check_stages {name} {
    global errors
    set from [get_registers -nowarn "$name\[0\]"]
    set to   [get_registers -nowarn "$name\[1\]"]
    if {![get_collection_size $from] || ![get_collection_size $to]} {
        puts "MISSING $name"
        incr errors
        return
    }
    foreach_in_collection reg [get_registers -nowarn "$name\[*\]"] {
        puts "CDC [get_node_info -name $reg] [get_cell_info -location [get_node_info -cell $reg]]"
    }
    set p [get_timing_paths -setup -from $from -to $to -npaths 1]
    if {![get_collection_size $p]} {
        puts "NO TIMED PATH $name"
        incr errors
    } else {
        foreach_in_collection path $p {
            puts "CDC $name setup slack [get_path_info $path -slack] ns"
            if {[get_path_info $path -slack] < 0} {incr errors}
        }
    }
}
check_stages "$base|online"
set mem "$base|iici_psram:memory"
check_stages "$mem|req_sync"
check_stages "$mem|ack_sync"

# The two clocks are unrelated. Check the fitted propagation delays of
# the held payload and the held read return using raw paths.
proc check_delay {label from to limit} {
    global errors
    set paths [get_path -from $from -to $to -npaths 1]
    if {![get_collection_size $paths]} {
        puts "MISSING $label"
        incr errors
        return
    }
    foreach_in_collection path $paths {
        set delay [get_path_info $path -arrival_time]
        puts "CDC $label delay $delay ns (limit $limit ns)"
        if {$delay > $limit} {incr errors}
    }
}
check_delay request [get_registers "$mem|request"] [get_registers "$mem|req_sync\[0\]"] 6.0
check_delay complete [get_registers "$mem|complete"] [get_registers "$mem|ack_sync\[0\]"] 20.0
check_delay direction [get_registers "$mem|writing"] [get_registers "$base|ch96_psram:phy|psram:*|*"] 12.0
foreach group {addr din mask} {
    check_delay $group [get_registers "$mem|$group\[*\]"] \
        [get_registers "$base|ch96_psram:phy|psram:*|*"] 12.0
}
check_delay reply [get_registers "$mem|reply\[*\]"] [get_registers "$mem|rdata\[*\]"] 35.0

# clk_k launches at 0 and 40 ns. phi2 enables the 50 MHz receiver at
# 20 ns. Confirm both analyses still time the address bus, including hold.
set src [get_registers {*|tg68k:cpu|TG68KdotC_Kernel:kernel|memaddr_delta_regb[*]}]
set dst [get_registers {*|tg68k:cpu|cyc_la[*]}]
foreach {mode launch latch} {-setup 0 20 -hold 40 20} {
    set paths [get_timing_paths $mode -from $src -to $dst -npaths 1]
    if {![get_collection_size $paths]} {
        puts "MISSING CPU $mode path"
        incr errors
    }
    foreach_in_collection path $paths {
        set l [get_path_info $path -launch_time]
        set c [get_path_info $path -latch_time]
        set slack [get_path_info $path -slack]
        puts "CPU $mode launch $l ns latch $c ns slack $slack ns"
        if {$l != $launch || $c != $latch || $slack < 0} {incr errors}
    }
}
project_close
if {$errors} {qexit -error}
puts "PASS Mac IIci memory synchronizers and held data paths"
