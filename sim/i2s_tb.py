import os
import math
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, FallingEdge, ReadOnly
from cocotb_tools.runner import get_runner

test_file = os.path.basename(__file__).replace(".py", "")


async def reset_dut(dut):
    dut.rst.value = 1
    dut.left_sample.value = 0
    dut.right_sample.value = 0
    dut.sample_valid.value = 0

    await ClockCycles(dut.clk, 3)

    await FallingEdge(dut.clk)
    dut.rst.value = 0


async def wait_and_load_sample(dut, left, right, valid=True):
    while True:
        await FallingEdge(dut.clk)
        if int(dut.sample_ready.value) == 1:
            dut.left_sample.value = left & 0xFFFFFF
            dut.right_sample.value = right & 0xFFFFFF
            dut.sample_valid.value = 1 if valid else 0
            break

    await RisingEdge(dut.clk)
    await FallingEdge(dut.clk)
    dut.sample_valid.value = 0


async def send_sample(dut, left, right):
    await wait_and_load_sample(dut, left, right, valid=True)


async def capture_frame(dut):
    left_bits = []
    right_bits = []

    for slot in range(32):
        await RisingEdge(dut.i2s_sclk)
        await ReadOnly()
        assert int(dut.i2s_lrclk.value) == 0, f"Expected LRCLK=0 at left slot {slot}"
        left_bits.append(int(dut.i2s_sdout.value))

    for slot in range(32):
        await RisingEdge(dut.i2s_sclk)
        await ReadOnly()
        assert int(dut.i2s_lrclk.value) == 1, f"Expected LRCLK=1 at right slot {slot}"
        right_bits.append(int(dut.i2s_sdout.value))

    assert left_bits[0] == 0, f"Expected left delay bit 0, got {left_bits[0]}"
    assert left_bits[25:32] == [0] * 7, f"Expected left zero padding, got {left_bits[25:32]}"
    assert right_bits[0] == 0, f"Expected right delay bit 0, got {right_bits[0]}"
    assert right_bits[25:32] == [0] * 7, f"Expected right zero padding, got {right_bits[25:32]}"

    left_val = 0
    for bit in left_bits[1:25]:
        left_val = (left_val << 1) | bit

    right_val = 0
    for bit in right_bits[1:25]:
        right_val = (right_val << 1) | bit

    return left_val, right_val


@cocotb.test()
async def test_reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())

    dut.rst.value = 1
    dut.left_sample.value = 0xFFFFFF
    dut.right_sample.value = 0xFFFFFF
    dut.sample_valid.value = 1

    await ClockCycles(dut.clk, 3)
    await ReadOnly()

    assert int(dut.i2s_mclk.value) == 0
    assert int(dut.i2s_sclk.value) == 0
    assert int(dut.i2s_lrclk.value) == 0
    assert int(dut.i2s_sdout.value) == 0
    assert int(dut.sample_ready.value) == 0

    await FallingEdge(dut.clk)
    dut.sample_valid.value = 0
    dut.rst.value = 0

    left_out, right_out = await capture_frame(dut)
    assert left_out == 0, f"Expected 0, got 0x{left_out:06X}"
    assert right_out == 0, f"Expected 0, got 0x{right_out:06X}"


@cocotb.test()
async def test_clock_dividers_and_ready(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    for cycle in range(2048):
        await ReadOnly()
        count = cycle % 1024
        assert int(dut.i2s_mclk.value) == ((count >> 1) & 1), f"MCLK mismatch at cycle {cycle}"
        assert int(dut.i2s_sclk.value) == ((count >> 3) & 1), f"SCLK mismatch at cycle {cycle}"
        assert int(dut.i2s_lrclk.value) == ((count >> 9) & 1), f"LRCLK mismatch at cycle {cycle}"
        expected_ready = 1 if count == 1023 else 0
        assert int(dut.sample_ready.value) == expected_ready, f"sample_ready mismatch at cycle {cycle}"
        await RisingEdge(dut.clk)


@cocotb.test()
async def test_silence(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    await send_sample(dut, 0, 0)
    left_out, right_out = await capture_frame(dut)

    assert left_out == 0, f"Expected 0, got 0x{left_out:06X}"
    assert right_out == 0, f"Expected 0, got 0x{right_out:06X}"


@cocotb.test()
async def test_bit_patterns(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    vectors = [
        (0xABCDEF, 0x123456),
        (0x800000, 0x000001),
        (0x000001, 0x800000),
        (0xFFFFFF, 0x000000),
        (0x000000, 0xFFFFFF),
        (0x555555, 0xAAAAAA),
    ]

    for left_in, right_in in vectors:
        await send_sample(dut, left_in, right_in)
        left_out, right_out = await capture_frame(dut)
        assert left_out == left_in, f"Left mismatch: expected 0x{left_in:06X}, got 0x{left_out:06X}"
        assert right_out == right_in, f"Right mismatch: expected 0x{right_in:06X}, got 0x{right_out:06X}"


@cocotb.test()
async def test_sdout_changes_on_sclk_falling_edge(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    await send_sample(dut, 0x555555, 0xAAAAAA)

    await ReadOnly()
    prev_sclk = int(dut.i2s_sclk.value)
    prev_sdout = int(dut.i2s_sdout.value)
    transitions = 0

    for _ in range(1024):
        await RisingEdge(dut.clk)
        await ReadOnly()
        curr_sclk = int(dut.i2s_sclk.value)
        curr_sdout = int(dut.i2s_sdout.value)

        if curr_sdout != prev_sdout:
            assert prev_sclk == 1 and curr_sclk == 0, (
                f"i2s_sdout changed outside SCLK falling edge: sclk {prev_sclk}->{curr_sclk}"
            )
            transitions += 1

        prev_sclk = curr_sclk
        prev_sdout = curr_sdout

    assert transitions > 0, "Expected i2s_sdout transitions during frame"


@cocotb.test()
async def test_hold_sample_when_invalid(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    await send_sample(dut, 0xA5A5A5, 0x3C3C3C)
    left_out, right_out = await capture_frame(dut)
    assert left_out == 0xA5A5A5 and right_out == 0x3C3C3C

    await wait_and_load_sample(dut, 0x111111, 0x222222, valid=False)
    left_hold, right_hold = await capture_frame(dut)
    assert left_hold == 0xA5A5A5, f"Expected held left 0xA5A5A5, got 0x{left_hold:06X}"
    assert right_hold == 0x3C3C3C, f"Expected held right 0x3C3C3C, got 0x{right_hold:06X}"

    await send_sample(dut, 0x765432, 0xFEDCBA)
    left_next, right_next = await capture_frame(dut)
    assert left_next == 0x765432, f"Expected 0x765432, got 0x{left_next:06X}"
    assert right_next == 0xFEDCBA, f"Expected 0xFEDCBA, got 0x{right_next:06X}"


@cocotb.test()
async def test_sine_waveform_stream(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    for i in range(16):
        left_signed = int(4000000 * math.sin(2 * math.pi * i / 16))
        right_signed = int(4000000 * math.cos(2 * math.pi * i / 8))
        left_in = left_signed & 0xFFFFFF
        right_in = right_signed & 0xFFFFFF

        await send_sample(dut, left_in, right_in)
        left_out, right_out = await capture_frame(dut)

        assert left_out == left_in, f"Frame {i} left mismatch: expected 0x{left_in:06X}, got 0x{left_out:06X}"
        assert right_out == right_in, f"Frame {i} right mismatch: expected 0x{right_in:06X}, got 0x{right_out:06X}"


@cocotb.test()
async def test_mid_frame_reset(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    await send_sample(dut, 0xFFFFFF, 0xFFFFFF)
    await ClockCycles(dut.clk, 200)

    await FallingEdge(dut.clk)
    dut.rst.value = 1
    await ReadOnly()

    assert int(dut.i2s_mclk.value) == 0
    assert int(dut.i2s_sclk.value) == 0
    assert int(dut.i2s_lrclk.value) == 0
    assert int(dut.i2s_sdout.value) == 0
    assert int(dut.sample_ready.value) == 0

    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0

    left_zero, right_zero = await capture_frame(dut)
    assert left_zero == 0 and right_zero == 0, f"Expected silence after reset, got 0x{left_zero:06X}, 0x{right_zero:06X}"

    await send_sample(dut, 0x13579B, 0x2468AC)
    left_out, right_out = await capture_frame(dut)
    assert left_out == 0x13579B, f"Expected 0x13579B, got 0x{left_out:06X}"
    assert right_out == 0x2468AC, f"Expected 0x2468AC, got 0x{right_out:06X}"


def my_module_runner():
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent

    sources = [
        proj_path / "hdl" / "i2s_transmitter.sv",
    ]

    build_test_args = ["-Wall"]

    runner = get_runner(sim)

    runner.build(
        sources=sources,
        hdl_toplevel="i2s_transmitter",
        always=True,
        build_args=build_test_args,
        timescale=("1ns", "1ps"),
        waves=True,
    )

    runner.test(
        hdl_toplevel="i2s_transmitter",
        test_module=test_file,
        waves=True,
    )


if __name__ == "__main__":
    my_module_runner()