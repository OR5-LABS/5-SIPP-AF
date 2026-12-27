# build.tcl - vivado -mode batch -source build.tcl -tclargs <repository> <work directory> <bootrom.mem> [CORE_DIV] [CLK_HZ]
# Bitstream of the Linux SoC. The core clock is 1000 MHz / CORE_DIV (20: 50 MHz). Exits with an error, without a
# bitstream, if timing is not met. Core clocks above 55 MHz use the slower, stronger directives. The device tree (sw/linux/af2.dts) must state the same clock as timebase.
lassign $argv root out rom div hz
if {$div eq ""} { set div 20.0; set hz 50000000 }
set_param general.maxThreads 4
file mkdir $out; file copy -force $rom $out/bootrom.mem
create_project -force -part xc7a100tcsg324-1 linux $out/prj
create_ip -name mig_7series -vendor xilinx.com -library ip -version 4.2 -module_name arty_ddr3
file copy -force $root/fpga/arty_ddr/mig/arty_ddr3.prj [file dirname [get_files arty_ddr3.xci]]/mig_a.prj
set_property -dict [list CONFIG.XML_INPUT_FILE mig_a.prj CONFIG.RESET_BOARD_INTERFACE Custom CONFIG.MIG_DONT_TOUCH_PARAM Custom CONFIG.BOARD_MIG_PARAM Custom] [get_ips arty_ddr3]
generate_target all [get_ips arty_ddr3]
set v $root/rtl/v2
foreach m {pkg fpu_pkg mem_pkg} { read_verilog -sv $v/af2_$m.sv }
foreach m {decode rvc alu div mul csr tage fpu_lzc fpu core} { read_verilog -sv $v/af2_$m.sv }
foreach f [glob $v/af2_mem_*.sv] { if {![string match *_pkg.sv $f]} { read_verilog -sv $f } }
read_verilog -sv $v/af2_top.sv
read_verilog -sv $root/fpga/arty_ddr/rtl/axi_cdc.sv {*}[glob $root/fpga/arty_ddr/rtl/arty_ddr3_*.sv]
read_verilog -sv [glob $root/fpga/arty_linux/rtl/*.sv]
read_mem $out/bootrom.mem
read_xdc $root/fpga/arty_linux/arty_linux.xdc
read_xdc $root/fpga/arty_ddr/rtl/arty_ddr3_soc.xdc
set_property processing_order LATE [get_files arty_ddr3_soc.xdc]
set_property include_dirs $v [current_fileset]
synth_ip [get_ips arty_ddr3]
synth_design -top arty_linux_top -part xc7a100tcsg324-1 -generic CORE_DIV=$div -generic CLK_HZ=$hz
write_checkpoint -force $out/synth.dcp
if {$div >= 18} { opt_design; place_design; phys_opt_design; route_design; phys_opt_design } else {
  opt_design -directive Explore
  place_design -directive ExtraTimingOpt
  phys_opt_design -directive AggressiveExplore
  route_design -directive AggressiveExplore
  phys_opt_design -directive AggressiveExplore
}
report_utilization -hierarchical -hierarchical_depth 4 -file $out/util.rpt
report_timing_summary -file $out/timing.rpt
report_timing -max_paths 30 -nworst 1 -unique_pins -file $out/paths.rpt
# crossings between the core clock and the memory clock: same check as in fpga/arty_ddr/scripts/build.tcl
set core_c [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *u_ddr/u_mmcm/CLKOUT0}]]
set ui_c   [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *u_ddr3_infrastructure/gen_mmcm.mmcm_i/CLKFBOUT}]]
puts "RESULT core clock [get_property PERIOD $core_c] ns, memory clock [get_property PERIOD $ui_c] ns"
report_cdc -details -from $core_c -to $ui_c -file $out/cdc_out.rpt
report_cdc -details -from $ui_c -to $core_c -file $out/cdc_in.rpt
set unsafe 0
foreach f {cdc_out cdc_in} { set t [read [open $out/$f.rpt]]; foreach {l id sev n} [regexp -all -inline -line {^(CDC-\d+)\s+(\w+)\s+(\d+)} $t] { puts "RESULT $f $id $sev $n"; if {$sev eq "Critical"} { set unsafe 1; puts "ERROR: unsafe crossing $id, see $out/$f.rpt" } } }
report_drc -file $out/drc.rpt
write_checkpoint -force $out/routed.dcp
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]; set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "RESULT CORE_DIV=$div WNS=$wns WHS=$whs"
if {$wns < 0 || $whs < 0} { puts "ERROR: timing not met, no bitstream"; exit 1 }
if {$unsafe} { puts "ERROR: unsafe clock crossing, no bitstream"; exit 1 }
write_bitstream -force $out/arty_linux.bit
puts "RESULT bitstream $out/arty_linux.bit"
