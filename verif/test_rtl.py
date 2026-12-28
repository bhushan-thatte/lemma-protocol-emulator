import random, sys, pathlib, pytest
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import rtl, test_model as tm, test_unplanned as tu, test_targets as tt, test_can as tc
from rtl import *
from isa import *
@pytest.fixture(scope="session", autouse=True)
def built(): rtl.build()
FW = [(tm.test_uart_tx, d) for d in (1, 3)] + [(tm.test_uart_rx, e) for e in (-.03, 0, .03)] + [(tm.test_autobaud, b) for b in (24, 65.1, 260.4)] + \
     [(tm.test_spi, d) for d in (1, 2, 7)] + [(tm.test_i2c, s) for s in (0, 200)] + [(tm.test_usb_ls,), (tm.test_ethernet,), (tm.test_uart_framing_error,)] + \
     [(tu.test_ws2812,), (tu.test_onewire, 0), (tu.test_onewire, 1), (tu.test_onewire_nobody_home,), (tu.test_ps2, 30), (tu.test_ps2, 50), (tu.test_swd, 2), (tu.test_swd, 5), (tu.test_usb_ls_rx, 15000, 12, 4), (tu.test_usb_ls_rx, -15000, 12, 4), (tu.test_usb_loopback,), (tu.test_eth10_rx, 61, 100, .5, 1), (tu.test_eth10_rx, 63, -100, .5, 0), (tu.test_eth_loopback,), (tu.test_i2s_duplex,), (tu.test_oled,),
     *[(tt.test_spi_modes, m, d, l) for m in (1, 2, 3) for d, l in ((2, 1), (5, 3))], (tt.test_jtag, 2), (tt.test_jtag, 7),
     (tt.test_spi_target, 10), (tt.test_spi_target, 13), (tt.test_i2c_target, 400), (tt.test_i2c_target, 1000),
     (tc.test_receive, 2, .005), (tc.test_transmit, 2, -.005), (tc.test_errors,), (tc.test_arbitration,), (tc.test_every_word_boundary,)]
@pytest.mark.parametrize("t", FW, ids=lambda t: t[0].__name__ + "".join(map(str, t[1:])))
def test_firmware_lockstep(t, monkeypatch):
    Rec.log = bytearray(); made = []
    monkeypatch.setattr(tm, "CHIP", lambda c: made.append(Rec(c)) or made[-1])
    t[0](*t[1:])
    for c in made: c.settle() if len(made) == 1 else None
    rc, out = replay(); print(out); assert rc == 0, out

def randword(rnd):
    """Mostly useful instructions, plus raw 20-bit noise: every encoding must match."""
    if rnd.random() < .15: return rnd.getrandbits(20)
    op = rnd.choice([JMP, WAIT, IN, OUT, OUT, IN, PUSHPULL, MOV, MOV, IRQ, SET]); sd = rnd.choice([0, 0, rnd.getrandbits(5)])
    n = rnd.choice([1, 1, 8, 0, rnd.getrandbits(5)])
    a = {JMP: lambda: rnd.randrange(10) << 6 | rnd.getrandbits(6), WAIT: lambda: rnd.getrandbits(1) << 11 | rnd.randrange(4) << 9 | rnd.randrange(8),
         IN: lambda: rnd.randrange(8) << 5 | n, OUT: lambda: rnd.choice([0, 1, 2, 3, 4, 7, 8, 9]) << 5 | n, PUSHPULL: lambda: rnd.getrandbits(3) << 9,
         MOV: lambda: rnd.randrange(10) << 8 | rnd.randrange(3) << 4 | rnd.randrange(8), IRQ: lambda: rnd.randrange(3) << 10 | rnd.getrandbits(3),
         SET: lambda: rnd.choice([0, 1, 2, 8]) << 5 | rnd.getrandbits(5)}[op]()
    return op << 17 | sd << 12 | a
def randcfg(rnd):
    so = rnd.getrandbits(1); sc = rnd.randrange(6 - so); wt = rnd.randrange(64)
    return Cfg(div=rnd.choice([0, 1, 1, 1, 2, 3, 7]), wrap_bot=rnd.randrange(64), wrap_top=wt, start=rnd.randrange(64), side_count=sc, side_opt=so, side_dir=rnd.getrandbits(1),
        side_base=rnd.getrandbits(4), out_base=rnd.getrandbits(4), out_count=rnd.getrandbits(4), set_base=rnd.getrandbits(4), set_count=rnd.randrange(6), in_base=rnd.getrandbits(4),
        jmp_pin=rnd.getrandbits(4), out_right=rnd.getrandbits(1), in_right=rnd.getrandbits(1), autopull=rnd.getrandbits(1), autopush=rnd.getrandbits(1),
        pull_thr=rnd.choice([8, 32, rnd.randrange(1, 33)]), push_thr=rnd.choice([8, 32, rnd.randrange(1, 33)]), crc_poly=rnd.getrandbits(32), crc_out=rnd.getrandbits(1), crc_in=rnd.getrandbits(1))
def fuzz(seed, runs, clocks, cov=None):
    rnd = random.Random(seed); Rec.log = bytearray()
    for _ in range(runs):
        c = Rec([randcfg(rnd), randcfg(rnd)]); c.imem = [randword(rnd) for _ in range(64)]
        c.pin_out, c.pin_oe, c.od_mask = rnd.getrandbits(15), rnd.getrandbits(8), rnd.getrandbits(8)
        for e in c.eng: e.en = True
        pads = rnd.getrandbits(13); hot = rnd.random()
        for t in range(clocks):
            if rnd.random() < hot: pads = rnd.getrandbits(13)
            if rnd.random() < .05: c.hset = 1 << rnd.randrange(8)
            if rnd.random() < .05: c.hclr = rnd.getrandbits(8)
            if cov is not None:
                pre = [(e.en and e.divc == 0 and e.delay == 0 and not e.bub, c.imem[e.pc] if e.ir is None else e.ir) for e in c.eng]
            c.clock(pads)
            if cov is not None:
                for (go, w), e in zip(pre, c.eng):
                    if go: k = (w >> 17, w >> 6 & 63 if w >> 17 in (0, 1, 4, 6) else (w & 0xFFF) >> (8 if w >> 17 == 5 else 5) & 15, e.stalled); cov[k] = cov.get(k, 0) + 1
            if rnd.random() < .2:
                i = rnd.randrange(2)
                if c.can_push(i): c.push(i, rnd.getrandbits(32))
            if rnd.random() < .2: c.pop(rnd.randrange(2))
            if rnd.random() < .1: c.abuse(rnd.randrange(2), rnd.getrandbits(32))
            if rnd.random() < .01: c.ctrl(rnd.choice([3, 3, 1, 2]), rnd.getrandbits(2), rnd.choice([0, 0, 1, 2, 3]))
            if rnd.random() < .1: c.poke(rnd.randrange(64), randword(rnd))
        c.settle()
    return replay()
def test_start_without_restart():
    rnd = random.Random(5); Rec.log = bytearray()
    for _ in range(60):
        cfg = [randcfg(rnd), randcfg(rnd)]
        for c in cfg: c.start = 0; c.wrap_top = rnd.choice([0, 1, 5])
        c = Rec(cfg); c.cold = True; c.imem = [randword(rnd) for _ in range(64)]
        for e in c.eng: e.en = True
        for _ in range(60): c.clock(rnd.getrandbits(13))
        c.settle()
    rc, out = replay(); assert rc == 0, out
def test_stop_and_resume():
    """Stop engines at any moment, also between a computed jump and its fetch, and resume without a restart."""
    rnd = random.Random(9); Rec.log = bytearray(); mid = 0
    for _ in range(40):
        cfg = [randcfg(rnd), randcfg(rnd)]
        for c in cfg: c.div = rnd.choice([1, 2, 3])
        c = Rec(cfg); jump = lambda: MOV << 17 | rnd.choice([0, 1]) << 12 | 9 << 8 | rnd.choice([1, 2, 6, 7])       # mov pc x/y/timer/crc
        c.imem = [jump() if rnd.random() < .5 else randword(rnd) for _ in range(64)]
        for e in c.eng: e.en = True
        for t in range(300):
            c.clock(rnd.getrandbits(13))
            if rnd.random() < .15:
                mid += sum(e.bub and e.wake == 0 for e in c.eng); c.ctrl(rnd.choice([3, 3, 3, 0, 1, 2]))
        c.settle()
    assert mid > 100
    rc, out = replay(); assert rc == 0, out
def test_random_lockstep():
    rc, out = fuzz(1, 300, 300); print(out); assert rc == 0, out
if __name__ == "__main__":                                   # long run: python3 tests/test_rtl.py SEEDS
    rtl.build(); cov = {}
    for s in range(int(sys.argv[1])):
        rc, out = fuzz(1000 + s, 400, 400, cov); print(s, out, flush=True)
        if rc: sys.exit(1)
    print("behaviour bins hit:", len(cov), "of which stalls:", sum(k[2] for k in cov))
