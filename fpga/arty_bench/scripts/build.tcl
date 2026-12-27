# vivado -mode batch -source scripts/build.tcl -tclargs <firmware.mem> <CLK_MHZ> <out dir>
# Exits non-zero (and writes no bitstream) if timing is not met.
lassign $argv mem mhz out
set root [file normalize [file join [file dirname [info script]] ..]]
set rtl  [file normalize $root/../../rtl/v2]
file mkdir $out
file copy -force [file normalize $mem] $out/firmware.mem
cd $out
foreach m {pkg fpu_pkg mem_pkg} { read_verilog -sv $rtl/af2_$m.sv }
foreach m {decode rvc alu div mul csr tage fpu_lzc fpu core top} { read_verilog -sv $rtl/af2_$m.sv }
foreach f [glob $rtl/af2_mem_*.sv] { if {![string match *_pkg.sv $f]} { read_verilog -sv $f } }
read_verilog -sv $root/rtl/arty_soc.sv $root/rtl/arty_top.sv
read_xdc $root/rtl/arty_a7_100t.xdc
read_mem firmware.mem
synth_design -top arty_top -part xc7a100tcsg324-1 -include_dirs $rtl -generic CLK_MHZ=$mhz
opt_design -directive Explore
place_design -directive ExtraTimingOpt
phys_opt_design -directive AggressiveExplore
route_design -directive AggressiveExplore
phys_opt_design -directive AggressiveExplore
report_utilization     -file util.rpt
report_utilization     -hierarchical -file util_hier.rpt
report_timing_summary  -file timing.rpt
report_timing -max_paths 30 -nworst 1 -unique_pins -file paths.rpt
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "RESULT clk=${mhz}MHz WNS=$wns WHS=$whs"
if {$wns < 0 || $whs < 0} { puts "ERROR: timing not met, do not use this bitstream"; exit 1 }
write_checkpoint -force routed.dcp   ;# lets swap_fw.tcl change the firmware without re-implementing
write_bitstream -force core.bit
