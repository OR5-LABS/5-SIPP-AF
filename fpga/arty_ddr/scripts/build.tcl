# build.tcl - vivado -mode batch -source build.tcl -tclargs <arty_ddr dir> <work dir> [ip]
# Generates the MIG from mig/arty_ddr3.prj and builds the DDR3 test bitstream. With "ip" it stops
# after generating the MIG and its example design (used by the simulation).
lassign $argv src out mode
set_param general.maxThreads 2
file mkdir $out
create_project -force -part xc7a100tcsg324-1 ddr $out/prj
create_ip -name mig_7series -vendor xilinx.com -library ip -version 4.2 -module_name arty_ddr3
file copy -force $src/mig/arty_ddr3.prj [file dirname [get_files arty_ddr3.xci]]/mig_a.prj
set_property -dict [list CONFIG.XML_INPUT_FILE mig_a.prj CONFIG.RESET_BOARD_INTERFACE Custom CONFIG.MIG_DONT_TOUCH_PARAM Custom CONFIG.BOARD_MIG_PARAM Custom] [get_ips arty_ddr3]
generate_target all [get_ips arty_ddr3]
puts "RESULT ip dir [file dirname [get_files arty_ddr3.xci]]"
if {$mode eq "ip"} { open_example_project -force -in_process -dir $out/ex [get_ips arty_ddr3]; exit }
read_verilog -sv [glob $src/rtl/*.sv]
read_xdc $src/rtl/ddr_top.xdc
read_xdc $src/rtl/arty_ddr3_soc.xdc
set_property processing_order LATE [get_files arty_ddr3_soc.xdc]
synth_ip [get_ips arty_ddr3]
synth_design -top ddr_top -part xc7a100tcsg324-1
opt_design; place_design; phys_opt_design; route_design
report_utilization -hierarchical -hierarchical_depth 3 -file $out/util.rpt
report_timing_summary -file $out/timing.rpt
report_drc -file $out/drc.rpt
report_methodology -file $out/meth.rpt
report_clocks -file $out/clocks.rpt
# the two user clocks: only two-stage pointer synchronisers (CDC-6), the reset (CDC-9) and enabled registers
# that load a stable word (CDC-15, CDC-26) are allowed
set core_c [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *u_ddr/u_mmcm/CLKOUT0}]]
set ui_c   [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *u_ddr3_infrastructure/gen_mmcm.mmcm_i/CLKFBOUT}]]
report_cdc -details -from $core_c -to $ui_c -file $out/cdc_out.rpt
report_cdc -details -from $ui_c -to $core_c -file $out/cdc_in.rpt
foreach f {cdc_out cdc_in} { set t [read [open $out/$f.rpt]]; foreach {l id sev n} [regexp -all -inline -line {^(CDC-\d+)\s+(\w+)\s+(\d+)} $t] { puts "RESULT $f $id $sev $n"; if {$sev eq "Critical"} { puts "ERROR: unsafe crossing $id, see $out/$f.rpt" } } }
report_io -file $out/io.rpt
write_checkpoint -force $out/routed.dcp
puts "RESULT WNS=[get_property SLACK [get_timing_paths -max_paths 1 -setup]] WHS=[get_property SLACK [get_timing_paths -max_paths 1 -hold]]"
puts "RESULT unrouted=[llength [get_nets -hierarchical -filter {ROUTE_STATUS == CONFLICTS || ROUTE_STATUS == UNROUTED}]]"
write_bitstream -force $out/ddr_top.bit
puts "RESULT bitstream $out/ddr_top.bit"
