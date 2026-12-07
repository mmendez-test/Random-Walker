# SPDX-FileCopyrightText: © 2026 Miguel Angel Méndez Méndez y Enrique Zamora Gallardo
# SPDX-License-Identifier: Apache-2.0

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles


CLK_PERIOD_NS = 40          # 25 MHz -- the frequency the RTL is designed for


@cocotb.test()
async def test_project(dut):
    dut._log.info("Start")

    clock = Clock(dut.clk, CLK_PERIOD_NS, unit="ns")
    cocotb.start_soon(clock.start())

    dut.ena.value = 1
    dut.ui_in.value = 0
    dut.uio_in.value = 0
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10)

    # 1 = gate-level netlist run (no long debounce sequences there).
    # Read after the first clock edges: at time 0 Icarus has not evaluated the
    # continuous assignment that drives gl_test yet, so it reads as 'z' and
    # int() raises "Cannot convert Logic('Z') to int".
    is_gl = int(dut.gl_test.value) == 1

    # --- reset state: one walker at (0,0), row 0 selected, all IO as outputs
    assert int(dut.uio_oe.value) == 0xFF, "uio_oe must drive all 8 IO pins"
    assert int(dut.uio_out.value) == 0x01, "row 0 should be selected after reset"
    assert int(dut.uo_out.value) == 0x01, "walker at (0,0) lights column 0 of row 0"

    # --- four walkers stacked on the same cell -> collision flag
    dut.ui_in.value = 0b0000_1100         # CNT1:CNT0 = 11 -> 4 walkers
    await ClockCycles(dut.clk, 2)
    assert int(dut.uio_out.value) == 0xFF, "collision should drive all row lines high"
    assert int(dut.uo_out.value) == 0x01

    dut.ui_in.value = 0                   # back to one walker
    await ClockCycles(dut.clk, 2)
    assert int(dut.uio_out.value) == 0x01

    # --- the row scan must run on its own (display is always on)
    dut.rst_n.value = 1
    await ClockCycles(dut.clk, 4100)      # > 4096 clocks = one scanned row
    assert int(dut.uio_out.value) == 0x02, "row 1 should be selected after ~4096 clocks"
    assert int(dut.uo_out.value) == 0x00, "nothing lit outside the walker's row"

    if is_gl:
        dut._log.info("Gate-level run: skipping the 10 ms debounce sequence")
        return

    # --- one debounced press advances the walker exactly one cell (RTL only)
    dut.ui_in.value = 0b0000_0010         # hold STEP
    await ClockCycles(dut.clk, 260_000)   # > 250,000 clocks = 10 ms at 25 MHz
    dut.ui_in.value = 0
    await ClockCycles(dut.clk, 260_000)   # release and let the debouncer settle

    # seed 0x8029: first direction bits {lfsr[7], lfsr[0]} = {0,1} -> down,
    # so one press moves (0,0) -> (0,1): the walker is lit on row 1 only
    seen_row0 = False
    seen_row1 = False
    for _ in range(40):
        await ClockCycles(dut.clk, 1000)
        uio = int(dut.uio_out.value)
        if uio == 0x01:  # row 0 is being scanned
            assert int(dut.uo_out.value) == 0x00, "nothing should be lit on row 0 after the step"
            seen_row0 = True
        elif uio == 0x02:  # row 1 is being scanned
            assert int(dut.uo_out.value) == 0x01, "after one step the walker should be at (x=0, y=1)"
            seen_row1 = True
        if seen_row0 and seen_row1:
            break
    assert seen_row0, "row 0 was never scanned"
    assert seen_row1, "row 1 was never scanned"
    dut._log.info("Test passed")
