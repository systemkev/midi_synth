import os
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, RisingEdge, FallingEdge, ReadOnly
from cocotb_tools.runner import get_runner

test_file = os.path.basename(__file__).replace(".py", "")

MIN_AUDIO = -(1 << 23)
MAX_AUDIO = (1 << 23) - 1

SIGNED_INPUTS = (
    "vco1_sine",
    "vco1_saw",
    "vco1_pulse",
    "vco1_triangle",
    "vco2_sine",
    "vco2_saw",
    "vco2_pulse",
    "vco2_triangle",
    "noise",
)

UNSIGNED_INPUTS = (
    "vco1_x",
    "vco1_y",
    "vco2_x",
    "vco2_y",
    "vco1_gain",
    "vco2_gain",
    "noise_gain",
)


def to_unsigned(value, width):
    return value & ((1 << width) - 1)


def to_signed(value, width):
    value = to_unsigned(value, width)
    if value & (1 << (width - 1)):
        return value - (1 << width)
    return value


def make_payload(**overrides):
    values = {
        "vco1_sine": 0,
        "vco1_saw": 0,
        "vco1_pulse": 0,
        "vco1_triangle": 0,
        "vco2_sine": 0,
        "vco2_saw": 0,
        "vco2_pulse": 0,
        "vco2_triangle": 0,
        "noise": 0,
        "vco1_x": 0,
        "vco1_y": 0,
        "vco2_x": 0,
        "vco2_y": 0,
        "vco1_gain": 0,
        "vco2_gain": 0,
        "noise_gain": 0,
    }
    values.update(overrides)
    return values


def drive_payload(dut, values):
    for name in SIGNED_INPUTS:
        getattr(dut, name).value = to_unsigned(values[name], 24)
    for name in UNSIGNED_INPUTS:
        getattr(dut, name).value = to_unsigned(values[name], 16)


def read_signed(signal, width):
    return to_signed(int(signal.value), width)


def weights(x, y):
    x = to_unsigned(x, 16)
    y = to_unsigned(y, 16)
    x_bar = (~x) & 0xFFFF
    y_bar = (~y) & 0xFFFF
    return (
        (x * y) >> 16,
        (x * y_bar) >> 16,
        (x_bar * y) >> 16,
        (x_bar * y_bar) >> 16,
    )


def oscillator_result(sine, saw, pulse, triangle, x, y, gain):
    weight_1, weight_2, weight_3, weight_4 = weights(x, y)
    weighted_sum = (
        (to_signed(sine, 24) * weight_1 >> 14)
        + (to_signed(saw, 24) * weight_2 >> 14)
        + (to_signed(pulse, 24) * weight_3 >> 14)
        + (to_signed(triangle, 24) * weight_4 >> 14)
    )
    waveform_mix = weighted_sum >> 2
    return waveform_mix * to_unsigned(gain, 16) >> 16


def expected_output(values):
    vco1 = oscillator_result(
        values["vco1_sine"],
        values["vco1_saw"],
        values["vco1_pulse"],
        values["vco1_triangle"],
        values["vco1_x"],
        values["vco1_y"],
        values["vco1_gain"],
    )
    vco2 = oscillator_result(
        values["vco2_sine"],
        values["vco2_saw"],
        values["vco2_pulse"],
        values["vco2_triangle"],
        values["vco2_x"],
        values["vco2_y"],
        values["vco2_gain"],
    )
    noise = to_signed(values["noise"], 24) * to_unsigned(values["noise_gain"], 16) >> 16
    mixed = (vco1 + vco2 + noise) >> 2
    return max(MIN_AUDIO, min(MAX_AUDIO, mixed))


async def assert_idle(dut, cycles, expected_audio=None):
    for _ in range(cycles):
        await RisingEdge(dut.clk)
        await ReadOnly()
        assert int(dut.audio_vld.value) == 0
        if expected_audio is not None:
            assert read_signed(dut.audio_out, 24) == expected_audio


async def reset_dut(dut):
    dut.rst.value = 1
    dut.vco_vld.value = 0
    drive_payload(dut, make_payload())
    await ClockCycles(dut.clk, 3)
    await FallingEdge(dut.clk)
    dut.rst.value = 0
    await RisingEdge(dut.clk)
    await ReadOnly()


async def run_transaction(dut, values, label):
    expected = expected_output(values)
    await FallingEdge(dut.clk)
    drive_payload(dut, values)
    dut.vco_vld.value = 1
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 0, f"{label}: audio_vld asserted on acceptance"
    await FallingEdge(dut.clk)
    dut.vco_vld.value = 0
    drive_payload(dut, make_payload())
    for _ in range(4):
        await RisingEdge(dut.clk)
        await ReadOnly()
        assert int(dut.audio_vld.value) == 0, f"{label}: audio_vld asserted too early"
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 1, f"{label}: audio_vld missing after fixed latency"
    observed = read_signed(dut.audio_out, 24)
    assert observed == expected, f"{label}: expected {expected}, got {observed}"
    return observed


async def run_busy_pulse(dut, first_values, ignored_values):
    expected = expected_output(first_values)
    await FallingEdge(dut.clk)
    drive_payload(dut, first_values)
    dut.vco_vld.value = 1
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 0
    await FallingEdge(dut.clk)
    drive_payload(dut, ignored_values)
    dut.vco_vld.value = 1
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 0
    await FallingEdge(dut.clk)
    drive_payload(dut, make_payload())
    dut.vco_vld.value = 0
    for _ in range(3):
        await RisingEdge(dut.clk)
        await ReadOnly()
        assert int(dut.audio_vld.value) == 0
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 1
    observed = read_signed(dut.audio_out, 24)
    assert observed == expected, f"busy pulse: expected {expected}, got {observed}"
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 0


async def run_continuous_valid(dut, values):
    expected = expected_output(values)
    await FallingEdge(dut.clk)
    drive_payload(dut, values)
    dut.vco_vld.value = 1
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 0
    for _ in range(4):
        await RisingEdge(dut.clk)
        await ReadOnly()
        assert int(dut.audio_vld.value) == 0
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 1
    assert read_signed(dut.audio_out, 24) == expected
    for _ in range(5):
        await RisingEdge(dut.clk)
        await ReadOnly()
        assert int(dut.audio_vld.value) == 0
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 1
    assert read_signed(dut.audio_out, 24) == expected
    await FallingEdge(dut.clk)
    dut.vco_vld.value = 0
    drive_payload(dut, make_payload())
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 0


async def abort_transaction(dut, values):
    await FallingEdge(dut.clk)
    drive_payload(dut, values)
    dut.vco_vld.value = 1
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 0
    await FallingEdge(dut.clk)
    dut.rst.value = 1
    dut.vco_vld.value = 0
    drive_payload(dut, make_payload())
    for _ in range(3):
        await RisingEdge(dut.clk)
        await ReadOnly()
        assert int(dut.audio_vld.value) == 0
        assert read_signed(dut.audio_out, 24) == 0
    await FallingEdge(dut.clk)
    dut.rst.value = 0
    await RisingEdge(dut.clk)
    await ReadOnly()
    assert int(dut.audio_vld.value) == 0
    assert read_signed(dut.audio_out, 24) == 0
    await assert_idle(dut, 6, 0)


@cocotb.test()
async def basic_test(dut):
    cocotb.start_soon(Clock(dut.clk, 10, unit="ns").start())
    await reset_dut(dut)

    assert int(dut.audio_vld.value) == 0
    assert read_signed(dut.audio_out, 24) == 0
    await assert_idle(dut, 6, 0)

    await run_transaction(dut, make_payload(vco1_gain=0xFFFF, vco2_gain=0xFFFF, noise_gain=0xFFFF), "zero sample")

    vco1_corners = make_payload(
        vco1_sine=2_400_000,
        vco1_saw=-1_700_000,
        vco1_pulse=1_100_000,
        vco1_triangle=-2_800_000,
        vco1_gain=0xFFFF,
    )
    vco2_corners = make_payload(
        vco2_sine=-2_300_000,
        vco2_saw=1_600_000,
        vco2_pulse=-1_000_000,
        vco2_triangle=2_700_000,
        vco2_gain=0xFFFF,
    )
    corner_controls = (
        ("sine", 0xFFFF, 0xFFFF),
        ("saw", 0xFFFF, 0),
        ("pulse", 0, 0xFFFF),
        ("triangle", 0, 0),
    )

    for waveform, x, y in corner_controls:
        values = dict(vco1_corners)
        values["vco1_x"] = x
        values["vco1_y"] = y
        await run_transaction(dut, values, f"vco1 {waveform} corner")

    for waveform, x, y in corner_controls:
        values = dict(vco2_corners)
        values["vco2_x"] = x
        values["vco2_y"] = y
        await run_transaction(dut, values, f"vco2 {waveform} corner")

    gain_path_cases = (
        (
            "vco1 gain path",
            make_payload(
                vco1_sine=-3_100_000,
                vco1_x=0xFFFF,
                vco1_y=0xFFFF,
                vco1_gain=0x8000,
            ),
        ),
        (
            "vco2 gain path",
            make_payload(
                vco2_saw=2_900_000,
                vco2_x=0xFFFF,
                vco2_y=0,
                vco2_gain=0x4000,
            ),
        ),
        (
            "noise gain path",
            make_payload(noise=-2_500_000, noise_gain=0xC000),
        ),
    )

    for label, values in gain_path_cases:
        await run_transaction(dut, values, label)

    await run_transaction(
        dut,
        make_payload(
            vco1_sine=3_000_000,
            vco1_saw=-2_000_000,
            vco1_pulse=1_500_000,
            vco1_triangle=-2_500_000,
            vco2_sine=-2_700_000,
            vco2_saw=1_900_000,
            vco2_pulse=-1_200_000,
            vco2_triangle=2_100_000,
            noise=1_700_000,
            vco1_x=0x8000,
            vco1_y=0x8000,
            vco2_x=0x6000,
            vco2_y=0x9000,
            vco1_gain=0,
            vco2_gain=0,
            noise_gain=0,
        ),
        "zero gains",
    )

    blend_values = make_payload(
        vco1_sine=2_750_000,
        vco1_saw=-1_400_000,
        vco1_pulse=900_000,
        vco1_triangle=-2_200_000,
        vco2_sine=-1_800_000,
        vco2_saw=2_600_000,
        vco2_pulse=-950_000,
        vco2_triangle=1_300_000,
        noise=-1_100_000,
        vco1_x=0x4000,
        vco1_y=0xA000,
        vco2_x=0xC000,
        vco2_y=0x2000,
        vco1_gain=0xC000,
        vco2_gain=0x8000,
        noise_gain=0x6000,
    )
    blend_output = await run_transaction(dut, blend_values, "intermediate blend")
    await assert_idle(dut, 3, blend_output)

    await run_transaction(
        dut,
        make_payload(
            vco1_sine=MAX_AUDIO,
            vco1_saw=MAX_AUDIO,
            vco1_pulse=MAX_AUDIO,
            vco1_triangle=MAX_AUDIO,
            vco2_sine=MAX_AUDIO,
            vco2_saw=MAX_AUDIO,
            vco2_pulse=MAX_AUDIO,
            vco2_triangle=MAX_AUDIO,
            noise=MAX_AUDIO,
            vco1_x=0xFFFF,
            vco1_y=0xFFFF,
            vco2_x=0xFFFF,
            vco2_y=0xFFFF,
            vco1_gain=0xFFFF,
            vco2_gain=0xFFFF,
            noise_gain=0xFFFF,
        ),
        "positive full scale",
    )

    await run_transaction(
        dut,
        make_payload(
            vco1_sine=MIN_AUDIO,
            vco1_saw=MIN_AUDIO,
            vco1_pulse=MIN_AUDIO,
            vco1_triangle=MIN_AUDIO,
            vco2_sine=MIN_AUDIO,
            vco2_saw=MIN_AUDIO,
            vco2_pulse=MIN_AUDIO,
            vco2_triangle=MIN_AUDIO,
            noise=MIN_AUDIO,
            vco1_x=0xFFFF,
            vco1_y=0xFFFF,
            vco2_x=0xFFFF,
            vco2_y=0xFFFF,
            vco1_gain=0xFFFF,
            vco2_gain=0xFFFF,
            noise_gain=0xFFFF,
        ),
        "negative full scale",
    )

    busy_first = make_payload(
        vco1_sine=-2_600_000,
        vco1_saw=1_800_000,
        vco1_pulse=-900_000,
        vco1_triangle=2_200_000,
        vco2_sine=1_500_000,
        vco2_saw=-1_100_000,
        vco2_pulse=700_000,
        vco2_triangle=-2_000_000,
        noise=-850_000,
        vco1_x=0x2000,
        vco1_y=0xD000,
        vco2_x=0xB000,
        vco2_y=0x5000,
        vco1_gain=0xE000,
        vco2_gain=0x7000,
        noise_gain=0x5000,
    )
    busy_ignored = make_payload(
        vco1_sine=7_000_000,
        vco1_saw=7_000_000,
        vco1_pulse=7_000_000,
        vco1_triangle=7_000_000,
        vco2_sine=7_000_000,
        vco2_saw=7_000_000,
        vco2_pulse=7_000_000,
        vco2_triangle=7_000_000,
        noise=7_000_000,
        vco1_x=0xFFFF,
        vco1_y=0xFFFF,
        vco2_x=0xFFFF,
        vco2_y=0xFFFF,
        vco1_gain=0xFFFF,
        vco2_gain=0xFFFF,
        noise_gain=0xFFFF,
    )
    await run_busy_pulse(dut, busy_first, busy_ignored)

    continuous_values = make_payload(
        vco1_sine=2_100_000,
        vco1_saw=-1_100_000,
        vco1_pulse=600_000,
        vco1_triangle=-1_800_000,
        vco2_sine=-1_600_000,
        vco2_saw=2_000_000,
        vco2_pulse=-700_000,
        vco2_triangle=900_000,
        noise=500_000,
        vco1_x=0x7000,
        vco1_y=0x3000,
        vco2_x=0x9000,
        vco2_y=0xB000,
        vco1_gain=0x9000,
        vco2_gain=0xB000,
        noise_gain=0x4000,
    )
    await run_continuous_valid(dut, continuous_values)

    await abort_transaction(dut, busy_first)
    recovery_output = await run_transaction(dut, blend_values, "post-reset recovery")
    await assert_idle(dut, 3, recovery_output)


def my_module_runner():
    sim = os.getenv("SIM", "icarus")
    proj_path = Path(__file__).resolve().parent.parent

    sources = [
        proj_path / "hdl" / "mixers" / "vco_mixer.sv",
    ]

    build_test_args = ["-Wall"]
    parameters = {}

    runner = get_runner(sim)

    runner.build(
        sources=sources,
        hdl_toplevel="vco_mixer",
        always=True,
        build_args=build_test_args,
        parameters=parameters,
        timescale=("1ns", "1ps"),
        waves=True,
    )

    runner.test(
        hdl_toplevel="vco_mixer",
        test_module=test_file,
        waves=True,
    )


if __name__ == "__main__":
    my_module_runner()
