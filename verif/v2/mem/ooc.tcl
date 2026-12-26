# vivado -mode batch -source ooc.tcl -tclargs <rtl dir> <ooc_top.sv> <out dir> <period ns> : area and routed timing on xc7a100tcsg324-1
lassign $argv rtl top out per
file mkdir $out; set_param general.maxThreads 2
read_verilog -sv [concat $rtl/af2_mem_pkg.sv [lsearch -all -inline -not [glob $rtl/af2_mem_*.sv] *_pkg.sv] $top]
set_property include_dirs $rtl [current_fileset]
if {[catch {synth_design -mode out_of_context -top ooc_top -part xc7a100tcsg324-1 -flatten_hierarchy rebuilt} e]} { puts "ERROR: $e"; exit 1 }
create_clock -period $per -name clk [get_ports clk]
report_utilization -hierarchical -file $out/hier_synth.rpt
puts "RESULT synthesis WNS=[get_property SLACK [get_timing_paths -max_paths 1 -setup]] at $per ns"
opt_design; place_design; phys_opt_design; route_design
report_utilization -hierarchical -file $out/hier.rpt
report_timing -max_paths 30 -nworst 1 -unique_pins -file $out/paths.rpt
report_methodology -file $out/meth.rpt
puts "RESULT routed WNS=[get_property SLACK [get_timing_paths -max_paths 1 -setup]] WHS=[get_property SLACK [get_timing_paths -max_paths 1 -hold]] at $per ns"
