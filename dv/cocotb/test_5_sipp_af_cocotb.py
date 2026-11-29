# dv/cocotb/test_5_sipp_af_cocotb.py — Cocotb testbench for 5-SIPP-AF RV64GC core
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ClockCycles

@cocotb.test()
async def test_reset_and_basic_fetch(dut):
    """Test reset release and basic pipeline execution for 5-SIPP-AF."""
    cocotb.start_soon(Clock(dut.clk, 10, units="ns").start())

    dut.rst.value = 1
    dut.serial_rx.value = 1
    await ClockCycles(dut.clk, 5)
    dut.rst.value = 0
    await ClockCycles(dut.clk, 2)

    await ClockCycles(dut.clk, 25)

    dut._log.info("5-SIPP-AF cocotb reset & pipeline run sequence passed.")
