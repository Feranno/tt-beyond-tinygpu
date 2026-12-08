"""The host for the tapeout step: what the microcontroller on the Tiny Tapeout demo board does.

It keeps the GPU's program and data memory and answers requests one byte at a time over the pins:
  uo_out = address (then the byte to store); ui_in = the host's byte
  uio_out bits: 0 req, 1 is_prog, 2 is_write, 3 done, 7 second;  uio_in bits: 4 start, 5 strobe, 6 dcr_we
"""
import sys
from pathlib import Path

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge, ReadOnly, RisingEdge

SUPPORT = Path(__file__).resolve().parent / "support"   # copies of asm/assembler.py and kernels/matadd.asm; threshold.asm
sys.path.insert(0, str(SUPPORT))
from assembler import assemble  # noqa: E402

REQ, PROG, WRITE, DONE, SECOND = 0, 1, 2, 3, 7
START, STROBE, DCR = 4, 5, 6


def matadd():
    return assemble((SUPPORT / "matadd.asm").read_text())


def threshold():
    return assemble((SUPPORT / "threshold.asm").read_text())


def bit(sig, k, name):
    v = sig.value
    assert v.is_resolvable, (f"`{name}` has x (unknown) or z (floating) bits: something in your module "
                             f"doesn't drive it yet. Every output pin needs a value, even if it's 0.")
    return (int(v) >> k) & 1


class Host:
    def __init__(self, dut, program=(), data=()):
        self.dut = dut
        self.prog = list(program) + [0] * (256 - len(program))
        self.data = list(data) + [0] * (256 - len(data))
        self.pins = 0                       # what the host drives on uio_in
        self.reads = self.writes = self.fetches = 0

    def set(self, k, v):
        self.pins = (self.pins & ~(1 << k)) | (int(v) << k)
        self.dut.uio_in.value = self.pins

    def out(self, k):
        return bit(self.dut.uio_out, k, "uio_out")

    def addr(self):
        v = self.dut.uo_out.value
        assert v.is_resolvable, "`uo_out` has x or z bits while req is 1: it should show the address."
        return int(v)

    async def reset(self):
        d = self.dut
        cocotb.start_soon(Clock(d.clk, 10, unit="ns").start())
        d.ena.value, d.ui_in.value, d.uio_in.value, d.rst_n.value = 1, 0, 0, 0
        await ClockCycles(d.clk, 3)
        await FallingEdge(d.clk)
        d.rst_n.value = 1
        await ClockCycles(d.clk, 2)

    async def pulse(self, k):
        """A 0 -> 1 -> 0 on one of our pins, held a few clocks so the chip's synchronizer sees it."""
        self.set(k, 1)
        await ClockCycles(self.dut.clk, 3)
        self.set(k, 0)
        await ClockCycles(self.dut.clk, 3)

    async def launch(self, threads):
        self.dut.ui_in.value = threads
        await self.pulse(DCR)
        self.set(START, 1)

    async def give(self, byte):
        self.dut.ui_in.value = byte
        await self.pulse(STROBE)

    async def wait_req(self, limit=2000):
        """Wait until the chip asks for something (req = 1) or says done. Returns 'req' or 'done'."""
        for _ in range(limit):
            await RisingEdge(self.dut.clk)
            await ReadOnly()
            if self.out(REQ):
                await FallingEdge(self.dut.clk)
                return "req"
            if self.out(DONE):
                await FallingEdge(self.dut.clk)
                return "done"
        raise AssertionError(f"Nothing happened for {limit} clocks: req (uio_out[0]) and done (uio_out[3]) stayed 0.")

    async def serve_one(self):
        """Answer one request, checking the pins as we go. Returns ('prog'|'read'|'write', address)."""
        a = self.addr()
        assert self.out(SECOND) == 0, "uio_out[7] (second) should be 0 at the start of a request."
        if self.out(PROG):
            word = self.prog[a]
            await self.give(word & 0xFF)
            assert self.out(REQ) and self.out(SECOND), ("After the low byte of an instruction, req should stay 1 "
                                                        "and second (uio_out[7]) should be 1: the high byte is next.")
            await self.give(word >> 8)
            self.fetches += 1
            return "prog", a
        if self.out(WRITE):
            await self.pulse(STROBE)                 # took the address
            assert self.out(REQ) and self.out(SECOND), ("After the host takes a store's address, req should stay 1, "
                                                        "second should be 1 and uo_out should show the data.")
            v = int(self.dut.uo_out.value)
            await self.pulse(STROBE)                 # took the data
            self.data[a] = v
            self.writes += 1
            return "write", a
        await self.give(self.data[a])
        self.reads += 1
        return "read", a

    async def run(self, threads, limit=400):
        await self.launch(threads)
        clocks = 0
        for _ in range(limit):
            what = await self.wait_req()
            if what == "done":
                return
            await self.serve_one()
        raise AssertionError(f"done (uio_out[3]) never went high after {limit} requests.")
