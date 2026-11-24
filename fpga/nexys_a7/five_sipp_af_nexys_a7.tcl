# =============================================================================
# five_sipp_af_nexys_a7.tcl — Vivado batch script (5-SIPP-AF on Nexys A7-100T).
# Same shape as five_sipp_es_nexys_a7.tcl.
# =============================================================================

if {[llength $argv] != 2} {
    puts "Usage: vivado -mode batch -source five_sipp_af_nexys_a7.tcl -tclargs <ROOT> <BUILD_DIR>"
    exit 1
}

set root      [lindex $argv 0]
set build_dir [lindex $argv 1]
set fpga_dir  $root/five_sipp_af/fpga/nexys_a7

file mkdir $build_dir
cd $build_dir

set fp [open $fpga_dir/five_sipp_af_nexys_a7.f r]
while {[gets $fp line] >= 0} {
    set line [string trim $line]
    if {$line eq "" || [string match "#*" $line]} { continue }
    set abs_path [file normalize $fpga_dir/$line]
    puts "read_verilog -sv $abs_path"
    read_verilog -sv $abs_path
}
close $fp

read_xdc $fpga_dir/five_sipp_af_nexys_a7.xdc

set_property part xc7a100tcsg324-1 [current_project]
set_property top five_sipp_af_nexys_a7 [current_fileset]

synth_design -top five_sipp_af_nexys_a7 -part xc7a100tcsg324-1

report_utilization -file $build_dir/five_sipp_af_nexys_a7_util.rpt
report_timing_summary -file $build_dir/five_sipp_af_nexys_a7_timing.rpt

# Uncomment to push all the way to a bitstream:
#   opt_design
#   place_design
#   route_design
#   write_bitstream -force $build_dir/five_sipp_af_nexys_a7.bit
