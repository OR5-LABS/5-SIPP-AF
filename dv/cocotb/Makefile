# dv/cocotb/Makefile — cocotb + Verilator verification for 5-SIPP-AF
TOPLEVEL_LANG = verilog
SIM ?= verilator
TOPLEVEL = five_sipp_af_soc
MODULE = test_5_sipp_af_cocotb
override VLT_VERSION := 5.049

ROOT := $(abspath ../..)
R := $(ROOT)/rtl/core
S := $(ROOT)/rtl/soc
F := $(ROOT)/shared/fpu/rtl

VERILOG_SOURCES = \
	$(R)/five_sipp_af_pkg.sv \
	$(R)/five_sipp_af_fpu_dp.sv \
	$(R)/five_sipp_af_fpu_dcmp.sv \
	$(R)/five_sipp_af_fpu_cvt.sv \
	$(R)/five_sipp_af_fpu_f2f.sv \
	$(R)/five_sipp_af_fpu_fma.sv \
	$(R)/five_sipp_af_fdivsqrt_dp.sv \
	$(F)/five_sipp_af_sp_fpu.sv \
	$(F)/five_sipp_af_sp_fdivsqrt.sv \
	$(R)/five_sipp_af_alu.sv \
	$(R)/five_sipp_af_regfile.sv \
	$(R)/five_sipp_af_fregfile.sv \
	$(R)/five_sipp_af_decode.sv \
	$(R)/five_sipp_af_compress.sv \
	$(R)/five_sipp_af_hazard.sv \
	$(R)/five_sipp_af_pmp.sv \
	$(R)/five_sipp_af_csr.sv \
	$(R)/five_sipp_af_bpred.sv \
	$(R)/five_sipp_af_div.sv \
	$(R)/five_sipp_af_mmu.sv \
	$(R)/five_sipp_af_core.sv \
	$(S)/five_sipp_af_bram.sv \
	$(S)/five_sipp_af_uart.sv \
	$(S)/five_sipp_af_clint.sv \
	$(S)/five_sipp_af_plic.sv \
	$(S)/five_sipp_af_keccak.sv \
	$(S)/five_sipp_af_trng.sv \
	$(S)/five_sipp_af_ntt.sv \
	$(S)/five_sipp_af_soc.sv

EXTRA_ARGS += -I$(R) -I$(F) -I$(S) \
	--timing --coverage-line \
	-Wno-fatal -Wno-SHORTREAL -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-PINMISSING -Wno-TIMESCALEMOD -Wno-UNDRIVEN -Wno-PINCONNECTEMPTY -Wno-CASEINCOMPLETE -Wno-BLKSEQ -Wno-DECLFILENAME -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-LATCH

PLUSARGS += +verilator+coverage+file+$(ROOT)/sim/cov_cocotb.dat

include $(shell cocotb-config --makefiles)/Makefile.sim
