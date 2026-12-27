# Clock crossing of arty_ddr3_soc: every path between the two clocks is a Gray pointer, a word that is stable
# when its pointer arrives, or the reset. One bound for data and pointers keeps their skew below a clock period.
set core_c [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *u_ddr/u_mmcm/CLKOUT0}]]
set ui_c   [get_clocks -of_objects [get_pins -hierarchical -filter {NAME =~ *u_ddr3_infrastructure/gen_mmcm.mmcm_i/CLKFBOUT}]]
set_max_delay -datapath_only -from $core_c -to $ui_c 10.0
set_max_delay -datapath_only -from $ui_c -to $core_c 10.0
