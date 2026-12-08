"""Tiny Tapeout tests for beyond-tinygpu. Pins only, so they also run on the gate-level netlist.

The host (tt_host.py) keeps program and data memory and answers the GPU one byte at a time,
as the demo board's microcontroller would.
"""
import random

import cocotb
from tt_host import PROG, Host, matadd, threshold


@cocotb.test()
async def test_first_fetches(dut):
    h = Host(dut, matadd())
    await h.reset()
    assert int(dut.uio_oe.value) == 0b1000_1111
    await h.launch(4)
    for want in (0, 1):
        assert await h.wait_req() == "req"
        assert h.out(PROG) and h.addr() == want, f"expected a fetch of address {want}"
        assert (await h.serve_one())[0] == "prog"


@cocotb.test()
async def test_matadd(dut):
    rng = random.Random(17)
    a = [rng.randrange(128) for _ in range(8)]
    b = [rng.randrange(128) for _ in range(8)]
    h = Host(dut, matadd(), a + b)
    await h.reset()
    await h.run(threads=8)
    want = [x + y for x, y in zip(a, b)]
    assert h.data[16:24] == want, f"C should be {want}, got {h.data[16:24]}"
    dut._log.info(f"matadd: {h.fetches} fetches, {h.reads} loads, {h.writes} stores")


@cocotb.test()
async def test_threshold_diverges(dut):
    """Pixels on both sides of 128 in every warp: each thread must follow its own side of the branch."""
    pixels = [10, 200, 127, 128, 255, 0, 130, 90, 140, 60, 129, 3, 250, 126, 77, 180]
    h = Host(dut, threshold(), pixels)
    await h.reset()
    await h.run(threads=16)
    want = [255 if p >= 128 else 0 for p in pixels]
    assert h.data[:16] == want, f"pixels should be {want}, got {h.data[:16]}"
