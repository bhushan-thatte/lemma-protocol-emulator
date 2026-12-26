# SPDX-License-Identifier: Apache-2.0
"""Chip-level tests through the real pins only, so the same file runs on RTL and on the gate-level
netlist. `Host` plays the RP2350: it loads assembled firmware over SPI at the documented speeds."""
import pathlib, random, sys
import cocotb
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, FallingEdge
R = pathlib.Path(__file__).resolve().parent.parent
sys.path[:0] = [str(R/"tools"), str(R/"verif")]
from asm import assemble
from sim import Cfg
from rtl import cfgwords

class Host:
    def __init__(s, dut, wdiv=4, rdiv=6): s.d, s.wdiv, s.rdiv = dut, wdiv, rdiv; s.ui = 0x20
    def pins(s, sck=0, cs=1, mosi=0): s.ui = s.ui & 0x8F | sck << 4 | cs << 5 | mosi << 6; s.d.ui_in.value = s.ui
    async def frame(s, cmd, words=(), read=0):
        """Inputs change on the falling clock edge; MISO is sampled right before SCK rises, like a real master."""
        out = [(cmd, 8)] + ([(0, 8)] if read else []) + [(w, 32) for w in words] + [(0, 32)]*read
        div = s.rdiv if read else s.wdiv; got = []
        s.pins(cs=0); await ClockCycles(s.d.clk, 4, rising=False)
        for v, n in out:
            acc = 0
            for i in reversed(range(n)):
                s.pins(0, 0, v >> i & 1); await ClockCycles(s.d.clk, div//2, rising=False)
                if read and n == 32: acc = acc << 1 | int(s.d.uo_out.value[7])
                s.pins(1, 0, v >> i & 1); await ClockCycles(s.d.clk, div - div//2, rising=False)
            got.append(acc)
        s.pins(0, 0); await ClockCycles(s.d.clk, 4, rising=False)
        s.pins(); await ClockCycles(s.d.clk, 4, rising=False)
        return got[2:] if read else None
    async def load(s, progs, over=({}, {})):
        """progs: firmware names, one per engine, packed into the shared instruction memory."""
        org, pin = 0, 0; mem = []
        for e, name in enumerate(progs):
            w, cfg, chip, _ = assemble((R/"prog"/f"{name}.lem").read_text(), origin=org)
            for k, v in over[e].items(): setattr(cfg, k, v)
            await s.frame(0x20 | e, cfgwords(cfg)); mem += [(org + i) << 24 | x for i, x in enumerate(w)]; org += len(w)
            pin |= chip.get("pin_out", 0) | chip.get("pin_oe", 0) << 16 | chip.get("od_mask", 0) << 24
        await s.frame(0x10, mem); await s.frame(0x30, [pin])
        en = (1 << len(progs)) - 1; await s.frame(0x40, [en | en << 8])
    async def push(s, e, *w): await s.frame(0x60 | e, w)
    async def stream(s, e, words):
        """One long push frame, throttled word by word on MISO instead of status polling."""
        s.pins(cs=0); await ClockCycles(s.d.clk, 4, rising=False)
        for v, n in [(0x60 | e, 8)] + [(w, 32) for w in words]:
            for i in reversed(range(n)):
                s.pins(0, 0, v >> i & 1); await ClockCycles(s.d.clk, s.wdiv//2, rising=False)
                s.pins(1, 0, v >> i & 1); await ClockCycles(s.d.clk, s.wdiv - s.wdiv//2, rising=False)
            s.pins(0, 0); await ClockCycles(s.d.clk, 4, rising=False)       # 6 clocks after the last rise
            while not int(s.d.uo_out.value[7]): await ClockCycles(s.d.clk, 1, rising=False)
        s.pins(); await ClockCycles(s.d.clk, 4, rising=False)
    async def status(s): return await s.frame(0x90, read=2)
    async def pop_wait(s, e, n, tries=400):
        r = []
        for _ in range(tries):
            k = (await s.status())[1] >> (8*e + 4) & 7
            if k: r += await s.frame(0x80 | e, read=min(k, n - len(r)))
            if len(r) == n: return r
        raise AssertionError(f"only {len(r)} of {n} words arrived")

async def start(dut, uio=0xFF, **kw):
    cocotb.start_soon(Clock(dut.clk, 16, unit="ns").start())
    h = Host(dut, **kw); h.pins(); dut.ena.value = 1; dut.uio_in.value = uio; dut.rst_n.value = 0
    await ClockCycles(dut.clk, 10, rising=False); dut.rst_n.value = 1; await ClockCycles(dut.clk, 5, rising=False)
    return h
def low(dut): return int(dut.uio_oe.value) & ~int(dut.uio_out.value) & 0xFF

@cocotb.test()
async def test_reset_and_identity(dut):
    h = await start(dut)
    assert int(dut.uio_oe.value) == 0, "pins must be inputs after reset"
    assert (await h.frame(0xA0, read=1))[0] >> 8 == 0x4C454D
    assert await h.status() == [0, 0]

@cocotb.test()
async def test_fifo_errors_are_reported(dut):
    h = await start(dut)
    await h.push(1, 1, 2, 3, 4, 5)
    assert await h.status() == [0x200, 0x0400]                 # 5th word refused, flag set, 4 kept
    assert await h.frame(0x80, read=1) == [0]
    assert (await h.status())[0] == 0x1200
    await h.frame(0x40, [1 << 31 | 0x030000]); assert await h.status() == [0, 0]

@cocotb.test()
async def test_irq_registers(dut):
    h = await start(dut)
    await h.frame(0x50, [0x81]); assert (await h.status())[0] == 0x81000000
    await h.frame(0x50, [0x8000]); assert (await h.status())[0] == 0x01000000

@cocotb.test()
async def test_uart_both_engines(dut):
    """Engine 0 transmits, engine 1 receives over a wire: both programs share the instruction memory."""
    h = await start(dut)
    await h.load(["uart_tx", "uart_rx"], ({"div": 4}, {"div": 4, "in_base": 1, "jmp_pin": 1}))
    async def wire():
        while True:
            await FallingEdge(dut.clk); dut.uio_in.value = 0xFD | (int(dut.uio_out.value) & 1) << 1
    t = cocotb.start_soon(wire())
    data = [0x55, 0x00, 0xFF, 0xA7]; await h.push(0, *data)
    got = await h.pop_wait(1, 4); t.cancel()
    assert [g >> 24 for g in got] == data and (await h.status())[0] >> 24 == 0

@cocotb.test()
async def test_spi_full_duplex(dut):
    h = await start(dut); tx = [0xC3, 0x5A, 0x01, 0xFE]; rep = [0x96, 0x0F, 0x80, 0x7D]; seen = []
    async def slave():
        bits = [b >> (7-i) & 1 for b in rep for i in range(8)] + [0]; p = 0
        while True:
            await FallingEdge(dut.clk); o = int(dut.uio_out.value); s = o >> 1 & 1
            if s and not p: seen.append(o & 1)
            if p and not s and len(bits) > 1: bits.pop(0)
            p = s; dut.uio_in.value = bits[0] << 2
    await h.load(["spi_master"], ({"div": 1}, {})); t = cocotb.start_soon(slave())
    await h.push(0, *[b << 24 for b in tx]); got = await h.pop_wait(0, 4); t.cancel()
    assert got == rep and [sum(seen[i*8+k] << (7-k) for k in range(8)) for i in range(4)] == tx

@cocotb.test()
async def test_i2c_register_write_and_read(dut):
    from test_model import I2CDev
    h = await start(dut); dev = I2CDev(stretch=40)
    def w(byte, s=0, p=0, ack=1): return s << 31 | p << 30 | byte << 22 | ack << 21
    async def bus():
        while True:
            await FallingEdge(dut.clk); l = low(dut); sda, scl = int(not l & 1) & dev.sda, int(not l & 2) & dev.scl
            dev.step(sda, scl); dut.uio_in.value = sda | scl << 1
    await h.load(["i2c_master"], ({"div": 2}, {})); t = cocotb.start_soon(bus())
    await h.push(0, w(0xA0, 1), w(0x10), w(0xDE), w(0xAD, p=1)); assert [g & 1 for g in await h.pop_wait(0, 4)] == [0]*4
    await h.push(0, w(0xA0, 1), w(0x10), w(0xA1, 1), w(0xFF, ack=0)); a = await h.pop_wait(0, 4)
    await h.push(0, w(0xFF, p=1)); b = await h.pop_wait(0, 1); t.cancel()
    assert dev.mem == {0x10: 0xDE, 0x11: 0xAD} and [a[3] >> 1, b[0] >> 1] == [0xDE, 0xAD]

@cocotb.test()
async def test_ethernet_streams_from_host(dut):
    """A minimum 10BASE-T frame is longer than the FIFO, so the host must stream it as it is sent."""
    import binascii
    h = await start(dut); f = random.Random(4).randbytes(60); w = []
    async def cap():
        while True: await FallingEdge(dut.clk); w.append(int(dut.uio_out.value) & 1)
    await h.load(["eth10_tx"]); t = cocotb.start_soon(cap())
    ws = [0x55555555, 0xD5555555] + [int.from_bytes(f[i:i+4], "little") for i in range(0, 60, 4)]
    await h.stream(0, ws)
    await ClockCycles(dut.clk, 1200); t.cancel()
    k = w.index(1) - 3; s = []
    while len(set(w[k:k+3])) == 1 and len(set(w[k+3:k+6])) == 1 and w[k] != w[k+3]: s.append(w[k+3]); k += 6
    by = bytes(sum(s[8*n+j] << j for j in range(8)) for n in range(len(s)//8))
    assert by == b"\x55"*7 + b"\xd5" + f + binascii.crc32(f).to_bytes(4, "little")

@cocotb.test()
async def test_replace_one_program_while_the_other_runs(dut):
    """Engine 0 keeps transmitting while the host rewrites engine 1's program."""
    h = await start(dut); await h.load(["uart_tx", "uart_tx"], ({"div": 4}, {"out_base": 1, "side_base": 1})); w = []
    async def cap():
        while True: await FallingEdge(dut.clk); w.append(int(dut.uio_out.value) & 1)
    t = cocotb.start_soon(cap()); data = [0x3C, 0x81, 0xE7, 0x18]; await h.push(0, *data)
    await h.frame(0x40, [1]); prog, cfg, _, _ = assemble("set pins 1\nh:\njmp h", origin=10); cfg.set_base = 9
    await h.frame(0x10, [(10 + i) << 24 | x for i, x in enumerate(prog)]); await h.frame(0x21, cfgwords(cfg)); await h.frame(0x40, [0x203])
    await ClockCycles(dut.clk, 1300); t.cancel()
    from test_model import uart_decode
    assert uart_decode(w, 32) == data and int(dut.uo_out.value) >> 1 & 1

@cocotb.test()
async def test_host_port_corner_cases(dut):
    h = await start(dut)
    await h.push(0, 0x11111111, 0x22222222, 0x33333333, 0x44444444)
    assert await h.status() == [0, 0x04]                       # exactly full is not an error
    # CS rises in the middle of a word: nothing is written, and the next frame starts clean
    for n in (3, 8, 21, 39):
        h.pins(cs=0); await ClockCycles(dut.clk, 4, rising=False)
        for i in range(n):
            b = 0x40FFFFFFFF >> (39 - i) & 1
            h.pins(0, 0, b); await ClockCycles(dut.clk, 4, rising=False); h.pins(1, 0, b); await ClockCycles(dut.clk, 4, rising=False)
        h.pins(0, 0); await ClockCycles(dut.clk, 4, rising=False); h.pins(); await ClockCycles(dut.clk, 4, rising=False)
        assert (await h.frame(0xA0, read=1))[0] >> 8 == 0x4C454D
        assert await h.status() == [0, 0x04], n
    # a long status read alternates its two words
    assert await h.frame(0x90, read=5) == [0, 0x04, 0, 0x04, 0]
    # MISO says "room" only while pushing
    h.pins(cs=0); await ClockCycles(dut.clk, 4, rising=False); hi = 0
    for i in range(40):
        b = 0x5100000000 >> (39 - i) & 1      # to engine 1, whose FIFO has room
        h.pins(0, 0, b); await ClockCycles(dut.clk, 4, rising=False); h.pins(1, 0, b); await ClockCycles(dut.clk, 4, rising=False); hi |= int(dut.uo_out.value) >> 7
    h.pins(0, 0); await ClockCycles(dut.clk, 4, rising=False); h.pins(); await ClockCycles(dut.clk, 4, rising=False)
    assert hi == 0

@cocotb.test()
async def test_status_and_late_words(dut):
    h = await start(dut)
    # engine 1 copies one word from TX to RX, then blocks on an empty TX FIFO
    w, cfg, _, _ = assemble(".wrap_target\npull\nmov isr osr\npush\n.wrap")
    await h.frame(0x10, [i << 24 | x for i, x in enumerate(w)]); await h.frame(0x21, cfgwords(cfg)); await h.frame(0x40, [0x202])
    assert await h.status() == [0x22, 0]                       # enabled and stalled, engine 1 only
    await h.push(1, 0xDEADBEEF); assert await h.frame(0x81, read=1) == [0xDEADBEEF]
    assert await h.frame(0x81, read=1) == [0]                  # empty reads as 0, not as the old word
    assert await h.status() == [0x2022, 0]
    await h.frame(0x40, [0x2]); assert await h.status() == [0x2022, 0]        # flags stay until cleared
    await h.frame(0x40, [1 << 31 | 0x2]); assert await h.status() == [0x22, 0]
    # once the FIFO has wrapped, its next slot holds an old word: empty must still read as 0
    for v in (5, 6, 7): await h.push(1, v); assert await h.frame(0x81, read=1) == [v]
    assert await h.frame(0x81, read=1) == [0]
    # a word that arrives while an empty read is on the wire is reported next time, not lost
    w, cfg, _, _ = assemble("set x 6\nw:\njmp x-- w [31]\nset x 21\nmov isr x\npush\nh:\njmp h", origin=20)
    await h.frame(0x40, [0]); await h.frame(0x10, [(20 + i) << 24 | x for i, x in enumerate(w)]); await h.frame(0x20, cfgwords(cfg)); await h.frame(0x40, [0x101])
    assert await h.frame(0x80, read=1) == [0]; s = await h.status(); assert s[1] == 0x10, "the word must have arrived during that read"
    assert await h.frame(0x80, read=1) == [21]

@cocotb.test()
async def test_both_fifos_and_every_pin(dut):
    h = await start(dut); w, cfg, _, _ = assemble(".wrap_target\npull\nmov isr osr\npush\n.wrap")
    await h.frame(0x10, [i << 24 | x for i, x in enumerate(w)])
    for e in (0, 1): await h.frame(0x20 | e, cfgwords(cfg))
    await h.frame(0x40, [0x303]); await h.push(0, 10, 11); await h.push(1, 20, 21)
    assert await h.frame(0x80, read=1) == [10] and await h.frame(0x81, read=2) == [20, 21] and await h.frame(0x80, read=1) == [11]
    # outputs: pins 0-7 are uio, pins 8-14 are uo[0]-uo[6]; each one alone
    for i in range(15):
        await h.frame(0x30, [0xFF << 16 | 1 << i])
        assert int(dut.uio_out.value) | (int(dut.uo_out.value) & 0x7F) << 8 == 1 << i and int(dut.uio_oe.value) == 0xFF, i
    # inputs: pins 0-7 are uio, 8-11 are ui[0]-ui[3], 12 is ui[7]
    await h.frame(0x30, [0]); w, cfg, _, _ = assemble("pull\nmov isr pins\npush")
    await h.frame(0x40, [0]); await h.frame(0x10, [i << 24 | x for i, x in enumerate(w)]); await h.frame(0x20, cfgwords(cfg)); await h.frame(0x40, [0x101])
    for i in range(13):
        dut.uio_in.value = 1 << i & 0xFF; h.ui = h.ui & 0x70 | (i - 8 < 4 and 1 << i >> 8 or 0) | (i == 12) << 7; h.pins()
        await h.push(0, 0); assert await h.frame(0x80, read=1) == [1 << i], i
