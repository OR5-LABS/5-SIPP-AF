#!/bin/bash
# Without the compiled simulation libraries in Vivado set SIMLIB to a directory with unisims_ver (compiled)
# and secureip_src (the encrypted 7-series models).
# xsim.sh <arty_ddr dir> <dir with ddr.gen and ddr3_model from "build.tcl ... ip"> <work dir> : simulation with the real controller
set -e
S=$1; G=$2; mkdir -p "$3"; cd "$3"; X=${XILINX_VIVADO:-$HOME/Vivado/2023.2}
U=$(dirname "$(find "$G/prj" -name arty_ddr3_mig_sim.v)"); M=$(dirname "$(find "$G" -name ddr3_model.sv | head -1)")
"$X/bin/xvlog" -sv -d x2Gb -d sg15E -d x16 -i "$M" "$M/ddr3_model.sv" "$S"/rtl/*.sv "$S/sim/tb_ddr_top.sv" > vlog.log 2>&1 || { grep ERROR vlog.log; exit 1; }
"$X/bin/xvlog" $(find "$U" -name '*.v' ! -name arty_ddr3_mig.v) "$X/data/verilog/src/glbl.v" >> vlog.log 2>&1 || { grep ERROR vlog.log; exit 1; }
L="-L unisims_ver -L secureip"
if [ -n "$SIMLIB" ]; then
  "$X/bin/xvlog" -work secureip=./secureip $(find "$SIMLIB/secureip_src" -name '*.vp') > sec.log 2>&1 || { grep ERROR sec.log | head; exit 1; }
  L="-L unisims_ver=$SIMLIB/unisims_ver -L secureip=./secureip"
fi
"$X/bin/xelab" -mt off $L -timescale 1ps/100fs tb_ddr_top glbl -s t > elab.log 2>&1 || { grep ERROR elab.log; exit 1; }
"$X/bin/xsim" t -R > sim.log 2>&1; grep -E "UART|calibration|END|TIMEOUT|ERROR" sim.log | sort | uniq -c | sort -rn | head -5; grep -E "UART|calibration done|END|TIMEOUT" sim.log
