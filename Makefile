# ============================================================================
# 5-SIPP-AF Top-Level Makefile (formerly 5-SIPP-AF, RV64GC Application-Class SoC)
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: all sim bench coremark dhrystone test isa arch fp fpu kernel sbi smp clean distclean help formal cocotb rand-cosim coverage

formal:
	bash formal/run_formal.sh

cocotb:
	$(MAKE) -C dv/cocotb

rand-cosim:
	python3 dv/riscv_dv/gen_and_cosim.py --seeds 5

coverage:
	bash tests/run_coverage.sh

all: sim

sim:
	./build.sh sim

bench: coremark dhrystone

coremark:
	cd coremark && ./run_coremark.sh

dhrystone:
	cd dhrystone && ./run_dhrystone.sh

fp:
	./run_fp.sh

fpu:
	./run_fpu_units.sh

isa:
	./run_isa.sh

arch:
	./build.sh arch

kernel:
	./run_protokernel.sh

sbi:
	./run_sbi.sh

smp:
	./run_smp.sh

test: sim bench fp fpu isa kernel sbi smp
	./run_tests.sh

clean:
	./build.sh clean
	rm -rf sim build/ *.vcd coremark/src/coremark_sim.log dhrystone/src/dhrystone_sim.log

distclean: clean
	rm -rf build/

help:
	@echo "5-SIPP-AF SoC Build System (Verilator 5.0+)"
	@echo "Targets:"
	@echo "  make sim        - Build Verilator simulator and run smoke test"
	@echo "  make bench      - Run CoreMark and Dhrystone 2.1 benchmarks"
	@echo "  make coremark   - Run CoreMark 1.0 benchmark"
	@echo "  make dhrystone  - Run Dhrystone 2.1 benchmark"
	@echo "  make fp         - Run official floating-point tests (rv64ud, rv64uf)"
	@echo "  make fpu        - Run FPU unit-level verification (divsqrt, multiplier)"
	@echo "  make isa        - Run official riscv-tests ISA suites (RV64GC privileged)"
	@echo "  make kernel     - Run multi-stage proto-kernel virtual-memory boot"
	@echo "  make sbi        - Run SBI runtime and supervisor mini-OS test"
	@echo "  make smp        - Run dual-core coherent SMP LR/SC and snoop tests"
	@echo "  make test       - Run all test suites and regressions via run_tests.sh"
	@echo "  make clean      - Remove build and simulation artifacts"
