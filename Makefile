# ============================================================================
# 5-SIPP-AF Top-Level Makefile (formerly 5-SIPP-AF, RV64GC Application-Class SoC)
# ============================================================================

SHELL := /usr/bin/env bash
PYTHON ?= python3

.PHONY: all sim test fpu kernel sbi smp clean distclean help

all: sim

sim:
	./build.sh sim

fpu:
	./run_fpu_units.sh

kernel:
	./run_protokernel.sh

sbi:
	./run_sbi.sh

smp:
	./run_smp.sh

test: sim fpu kernel sbi smp
	./run_tests.sh

clean:
	./build.sh clean
	rm -rf sim build/ *.vcd

distclean: clean
	rm -rf build/

help:
	@echo "5-SIPP-AF SoC Build System (Verilator 5.0+)"
	@echo "Targets:"
	@echo "  make sim        - Build Verilator simulator and run smoke test"
	@echo "  make fpu        - Run FPU unit-level verification (divsqrt, multiplier)"
	@echo "  make kernel     - Run multi-stage proto-kernel virtual-memory boot"
	@echo "  make sbi        - Run SBI runtime and supervisor mini-OS test"
	@echo "  make smp        - Run dual-core coherent SMP LR/SC and snoop tests"
	@echo "  make test       - Run all test suites and regressions via run_tests.sh"
	@echo "  make clean      - Remove build and simulation artifacts"
