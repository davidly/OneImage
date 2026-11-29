if {$argc != 2} {
    error "Usage: vivado -mode batch -source build.tcl -tclargs program.oi output-directory"
}
set here [file dirname [file normalize [info script]]]
set rtl [file dirname $here]
set image [file normalize [lindex $argv 0]]
set output [file normalize [lindex $argv 1]]
file mkdir $output
cd $output
set boot [exec python3 [file join $rtl simulate.py] --ram-bytes 16384 --write-hex ram.hex $image]
if {![regexp {ADDRESS_BITS=14 RESET_PC=0x([0-9a-fA-F]+) RESET_SP=0x([0-9a-fA-F]+)} $boot unused pc sp]} {
    error "Unexpected image loader output: $boot"
}
read_verilog [list [file join $rtl oneimage_core.v] [file join $rtl oneimage_ram.v] \
    [file join $here oneimage_uart_console.v] [file join $here oneimage_arty_a7.v]]
read_xdc [file join $here arty_a7.xdc]
synth_design -top oneimage_arty_a7 -part xc7a100tcsg324-1 \
    -generic [list RESET_PC=[expr 0x$pc] RESET_SP=[expr 0x$sp]]
opt_design
place_design
route_design
report_utilization -file utilization.rpt
report_timing_summary -file timing.rpt
set setup [get_timing_paths -delay_type max -max_paths 1]
set hold [get_timing_paths -delay_type min -max_paths 1]
if {![llength $setup] || ![llength $hold] ||
    [get_property SLACK $setup] < 0 || [get_property SLACK $hold] < 0} {
    error "Timing did not pass. See timing.rpt."
}
write_bitstream -force oneimage.bit
