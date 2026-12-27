"""Protocols added after the RTL was written. Each device model below sees only the wires and fails the test when a
datasheet limit is broken. Times are in microseconds; US is clocks per microsecond in that test."""
import random, pytest
import test_model as tm

def drives(c, m):
    """Pins of an open-drain bus that the chip pulls low. Driving one high could fight another device."""
    assert not c.pad_oe() & c.pad_out() & m, "open-drain line driven high"
    return c.pad_oe() & ~c.pad_out() & m

# ---------- WS2812: limits of the WS2812B data sheet (0.40/0.85 and 0.80/0.45 us, each +-0.15)
def ws2812_decode(w, us):
    e = [i for i in range(1, len(w)) if w[i] != w[i-1]]; assert w[0] == 0 and len(e) % 2 == 0
    bits = []
    for k in range(0, len(e), 2):
        hi = (e[k+1] - e[k]) / us; lo = (e[k+2] - e[k+1]) / us if k + 2 < len(e) else None
        b = int(hi > .6); assert abs(hi - (.8 if b else .4)) <= .15, hi
        if lo is not None: assert abs(lo - (.45 if b else .85)) <= .15, lo
        bits.append(b)
    return bits
def test_ws2812():
    rnd = random.Random(1); leds = [0xFF0000, 0x00FF00, 0x0000FF, 0xAAAAAA] + [rnd.getrandbits(24) for _ in range(12)]
    c = tm.load("ws2812", div=7); q = [v << 8 for v in leds]; w = []
    for _ in range(70*24*17):
        if q and c.can_push(0): c.push(0, q.pop(0))
        c.clock(0); w.append(c.pad_out() & 1 if c.pad_oe() & 1 else 0)
    b = ws2812_decode(w, 60); assert len(b) == 24*16
    assert [int("".join(map(str, b[24*i:24*i+24])), 2) for i in range(16)] == leds

# ---------- 1-Wire: a DS18B20-like device; `slow` picks the late or early end of every device tolerance
def crc8(bs):
    c = 0
    for b in bs:
        for i in range(8): m = (c ^ b >> i) & 1; c = c >> 1 ^ (0x8C if m else 0)
    return c
class OneWire:
    def __init__(s, us, rom, slow): s.us, s.rom, s.slow, s.t, s.p, s.fall, s.rise = us, rom, slow, 0, 1, None, None; s.drv = []; s.mode = "off"; s.got = []; s.resets = 0; s.nslot = 0
    def pull(s): return any(a <= s.t < b for a, b in s.drv)          # device holds the line low
    def step(s, master):                                             # master: 1 = released
        s.t += 1; us = s.us
        if s.p and not master:
            if s.rise is not None: assert s.t - s.rise >= 1*us, "recovery"
            if s.fall is not None and s.mode in ("cmd", "send"): assert s.t - s.fall >= 60*us, "slot too short"
            s.fall = s.t
            if s.mode == "send" and s.out:                           # read slot: data valid for at least 15 us
                if not s.out.pop(0): s.drv = [(s.t, s.t + (60 if s.slow else 15)*us)]
        if not s.p and master:
            low = (s.t - s.fall) / us; s.rise = s.t
            if low >= 480:
                assert low <= 640; s.resets += 1; s.mode, s.bits = "cmd", []
                s.drv = [(s.t + (60 if s.slow else 15)*us, s.t + (60+240 if s.slow else 15+60)*us)]; s.fall = None; s.free = s.t + 480*us
            else:
                assert 1 <= low <= 15 or 60 <= low <= 120, f"slot low for {low} us"
                assert s.t > s.free, "slot during presence"
                if s.mode == "cmd":
                    s.bits.append(int(low <= 15))
                    if len(s.bits) == 8:
                        s.got.append(sum(b << i for i, b in enumerate(s.bits))); s.bits = []
                        if s.got[-1] == 0x33: s.mode = "send"; s.out = [b >> i & 1 for b in s.rom for i in range(8)]; s.fall0 = s.fall
        s.p = master
@pytest.mark.parametrize("slow", [0, 1])
def test_onewire(slow):
    us = 6; rnd = random.Random(slow); rom = [0x28] + [rnd.randrange(256) for _ in range(6)]; rom.append(crc8(rom)); d = OneWire(us, rom, slow)
    c = tm.load("onewire", div=2*us); q = [1, 0x33 << 1] + [0xFF << 1]*8; n = len(q); got = []
    for _ in range(us*(1000 + 9*8*75)):
        if q and c.can_push(0): c.push(0, q.pop(0))
        m = int(not drives(c, 1)); d.step(m); c.clock(m & (not d.pull())); v = c.pop(0)
        if v is not None: got.append(v)
    assert len(got) == n and got[0] == 0 and d.resets == 1 and d.got == [0x33]
    assert [v >> 24 for v in got[2:]] == rom and crc8([v >> 24 for v in got[2:]]) == 0
def test_onewire_nobody_home():
    c = tm.load("onewire", div=12); c.push(0, 1); got = []
    for _ in range(6*1000):
        c.clock(int(not drives(c, 1))); v = c.pop(0)
        if v is not None: got.append(v)
    assert got == [1 << 31]

# ---------- PS/2: a keyboard that sends scan codes and accepts commands
class Keyboard:
    def __init__(s, us, half, send): s.us, s.h, s.q, s.t = us, half*us, list(send), 0; s.clk = s.dat = 1; s.st = "idle"; s.wait = 100*us; s.low = 0; s.cmds = []; s.pd = 1; s.dlow = 0
    def step(s, mclk, mdat):
        """mclk, mdat: the host's side of each line, 1 = released"""
        s.t += 1; line = mdat & s.dat
        s.low = s.low + 1 if not mclk else 0
        if not mclk: s.dlow = s.dlow + 1 if not mdat else 0
        if not mclk: s.held = s.low
        if s.st == "idle":
            if not mclk: s.st = "inhibit"
            elif s.wait: s.wait -= 1
            elif s.q:
                b = s.q.pop(0); s.f = [0] + [b >> i & 1 for i in range(8)] + [1 ^ bin(b).count("1") & 1, 1]; s.st = "tx"; s.k = 0; s.n = 0
        elif s.st == "inhibit":
            if mclk: assert s.held >= 100*s.us, "request to send too short"; assert not mdat and s.dlow >= 5*s.us, "start bit not set up"; s.st = "rx"; s.k = -200*s.us; s.n = 0; s.b = []
        elif s.st == "tx":                                          # data changes in the middle of clock high
            if s.k == 0: s.dat = s.f[s.n]
            if s.k == s.h // 2: s.clk = 0
            if s.k == s.h // 2 + s.h: s.clk = 1
            s.k += 1
            if s.k == 2*s.h:
                s.k = 0; s.n += 1
                if s.n == 11: s.dat = 1; s.st = "idle"; s.wait = 50*s.us
        elif s.st == "rx":                                          # the device clocks 11 times and samples while the clock is high
            if s.k >= 0:
                if s.k == 0: s.clk = 0
                if s.k == s.h: s.clk = 1
                if s.clk and s.k > s.h: assert mdat == s.pd, "host moved data while the clock was high"
                if s.k == s.h + s.h // 2 and s.n < 10: s.b.append(line)
                if s.n == 9 and s.k == 2*s.h - 1: s.dat = 0         # acknowledge during the 11th pulse
            s.k += 1
            if s.k == 2*s.h:
                s.k = 0; s.n += 1
                if s.n == 11:
                    s.dat = 1; v = sum(x << i for i, x in enumerate(s.b)); s.st = "idle"; s.wait = 100*s.us
                    assert s.b[9] == 1 and sum(s.b[:9]) & 1, s.b; s.cmds.append(v & 255)
        s.pd = mdat
@pytest.mark.parametrize("half", [30, 50])                          # 16.7 kHz and 10 kHz: both ends of the clock range
def test_ps2(half):
    us = 4; keys = [0x1C, 0xF0, 0x1C, 0x00, 0xFF]; k = Keyboard(us, half, keys)
    c = tm.load("ps2_host", div=us); got = []; cmds = [0xED, 0x02]; todo = list(cmds)
    par = lambda b: 1 ^ bin(b).count("1") & 1
    for t in range(us*2*half*11*9 + us*4000):
        if todo and k.st == "idle" and (k.wait or not k.q) and len(got) >= 2 and t > us*3000*(3 - len(todo)): b = todo.pop(0); c.push(0, 1 << 9 | par(b) << 8 | b)
        low = drives(c, 3); md, mc = int(not low & 1), int(not low & 2)
        k.step(mc, md); c.clock((md & k.dat) | (mc & k.clk) << 1); v = c.pop(0)
        if v is not None: got.append(v >> 21)
    assert k.cmds == cmds and got.count(0) == len(cmds)             # both commands arrived and were acknowledged
    fr = [g for g in got if g]; assert [g >> 1 & 255 for g in fr] == keys
    assert all(not g & 1 and g >> 10 == 1 and bin(g >> 1 & 0x1FF).count("1") & 1 for g in fr)

# ---------- SWD: a debug port with IDCODE, one register, parity checks and a contention check
class SwdTarget:
    def __init__(s, idcode): s.id, s.sel, s.p, s.drive, s.v, s.ones, s.st, s.n, s.sh = idcode, 0, 0, 0, 1, 0, "dead", 0, []; s.log = []; s.nx = None
    def step(s, clk, hd, line):
        assert not (s.drive and hd), "both sides drive SWDIO"
        if clk and not s.p: s.edge(line)
        s.p = clk
    def edge(s, b):
        s.ones = s.ones + 1 if b else 0
        if not s.drive and s.ones >= 50: s.st = "idle"; s.sh = []; return
        if s.st == "idle":
            if b: s.st = "req"; s.sh = [1]
        elif s.st == "req":
            s.sh.append(b)
            if len(s.sh) == 8:
                _, ap, rd, a2, a3, par, stop, park = s.sh; assert par == (ap ^ rd ^ a2 ^ a3) and not stop and park, s.sh
                s.rd, s.a, s.ap = rd, a2 << 2 | a3 << 3, ap; s.st = "ack"; s.n = 0
        elif s.st == "ack":                                     # the first edge here ends the turnaround: start driving
            val = s.id if s.a == 0 else s.sel
            seq = [1, 0, 0] + ([val >> i & 1 for i in range(32)] + [bin(val).count("1") & 1] if s.rd else [])
            if s.n < len(seq): s.drive, s.v = 1, seq[s.n]; s.n += 1
            else: s.drive = 0; s.log.append(("R", s.a)) if s.rd else None; s.after = "idle" if s.rd else "data"; s.st = "turn"; s.sh = []
        elif s.st == "turn": s.st = s.after                     # one clock with nobody driving (ADIv5 turnaround)
        elif s.st == "data": s.data(b)
    def data(s, b):
        s.sh.append(b)
        if len(s.sh) == 33:
            v = sum(x << i for i, x in enumerate(s.sh[:32])); assert s.sh[32] == bin(v).count("1") & 1, "write parity"
            s.sel = v; s.log.append(("W", s.a, v)); s.st = "idle"
@pytest.mark.parametrize("div", [2, 5])
def test_swd(div):
    t = SwdTarget(0x2BA01477); c = tm.load("swd", div=div)
    def run(drive, n, bits=0):
        c.push(0, drive | n-1 << 1 | bits << 8)
        for _ in range(4*div*(n + 8) + 40):
            hd = c.pad_oe() & 1; line = c.pad_out() & 1 if hd else t.v if t.drive else 1
            t.step(c.pad_out() >> 1 & 1, hd, line); c.clock(line); v = c.pop(0)
            if v is not None: return v >> (32 - n)
        raise AssertionError("no reply")
    def req(rd, a): p = rd ^ (a >> 2 & 1) ^ (a >> 3 & 1); return 1 | rd << 2 | (a >> 2 & 1) << 3 | (a >> 3 & 1) << 4 | p << 5 | 1 << 7
    def read(a):
        run(1, 8, req(1, a)); assert run(0, 4) >> 1 == 1, "ACK"
        v = run(0, 32); assert run(0, 2) & 1 == bin(v).count("1") & 1; return v
    def write(a, v):
        run(1, 8, req(0, a)); assert run(0, 5) >> 1 & 7 == 1, "ACK"
        run(1, 24, v & 0xFFFFFF); run(1, 9, v >> 24 | (bin(v).count("1") & 1) << 8)
    for _ in range(3): run(1, 24, 0xFFFFFF)
    run(1, 8, 0)
    assert read(0) == 0x2BA01477
    for v in (0, 0xFFFFFFFF, 0x80000001, 0x12345678): write(8, v); assert read(8) == v
    assert t.log[0] == ("R", 0) and len(t.log) == 9

# ---------- USB low speed, receive. The transmitter here is independent of the engine's own.
def usb_wave(pkt, bit, skew=0, jitter=0, rnd=None, idle=200):
    """samples of (D-, D+) per clock; `bit` in clocks may be fractional; `skew` clocks with both lines low at each change"""
    s, lev, ones = [], 0b10, 0
    for i in range(8*len(pkt)):
        b = pkt[i >> 3] >> (i & 7) & 1
        if b: ones += 1
        else: lev ^= 3; ones = 0
        s.append(lev)
        if ones == 6: lev ^= 3; ones = 0; s.append(lev)
    s += [0, 0, 0b10]; w = [0b10]*idle; t = float(idle); prev = 0b10
    for k, v in enumerate(s):
        t += bit; end = round(t + (rnd.uniform(-jitter, jitter) if rnd and v and k < len(s)-1 and s[k+1] else 0)); n = end - len(w)
        z = min(skew, n) if v != prev and v and prev else 0
        w += [0]*z + [v]*(n - z); prev = v
    return w
def crc16(p):
    c = 0xFFFF
    for b in p:
        for i in range(8): c = c >> 1 ^ (0xA001 if (c ^ b >> i) & 1 else 0)
    c ^= 0xFFFF; return [c & 255, c >> 8]
def usb_receive(w):
    c = tm.load("usb_ls_rx"); got = []
    for v in w + [0b10]*300:
        c.clock((v & 1) | v & 2); x = c.pop(0)                       # pin 0 = D+, pin 1 = D-
        if x is not None: got.append(x)
    return got
@pytest.mark.parametrize("ppm,skew,jitter", [(0, 0, 0), (15000, 0, 0), (-15000, 0, 0), (0, 12, 0), (15000, 12, 4), (-15000, 12, 4), (0, 0, 6)])
def test_usb_ls_rx(ppm, skew, jitter):
    rnd = random.Random(ppm + skew + jitter); w = []; pkts = []
    for pay in ([], [0x00]*8, [0xFF]*8, [0x7E, 0xFC, 0xFF, 0x3F, 1, 2, 3, 0xFF], [0xFF, 0xFF, 0xFC], [rnd.randrange(256) for _ in range(8)], [rnd.randrange(256) for _ in range(8)]):
        p = [0x80, 0xD2] if not pay else [0x80, 0xC3] + pay + crc16(pay); pkts.append(p)
        w += usb_wave(p, 40*(1 + ppm/1e6), skew, jitter, rnd, idle=rnd.randrange(80, 200))
    got = usb_receive(w); out, cur = [], []
    for x in got:
        if x == 0xFFFFFFFF: out.append(cur); cur = []
        else: assert not x & 0xFFFFFF; cur.append(x >> 24)
    assert out == pkts and not cur
def test_usb_loopback():
    """the engine's transmitter into the engine's receiver, on one chip, through the pins"""
    from asm import assemble
    a, ca, _, _ = assemble((tm.R/"prog/usb_ls_tx.lem").read_text()); b, cb, _, _ = assemble((tm.R/"prog/usb_ls_rx.lem").read_text(), origin=len(a)); ca.div = 5
    c = tm.CHIP([ca, cb]); c.imem[:len(a)+len(b)] = a + b
    for e in c.eng: e.en = True
    p = [0x80, 0x4B, 0xFF, 0xFF, 0x00, 0x7F] + crc16([0xFF, 0xFF, 0x00, 0x7F]); q = list(p); got = []
    for t in range(40*8*12):
        if q and c.can_push(0): c.push(0, q.pop(0))
        c.clock(c.pad_out() & 3 if c.pad_oe() & 3 == 3 else 2); x = c.pop(1)
        if x is not None: got.append(x)
    assert got == [x << 24 for x in p] + [0xFFFFFFFF]

# ---------- 10BASE-T receive
def crc32(p):
    c = 0xFFFFFFFF
    for b in p:
        for i in range(8): c = c >> 1 ^ (0xEDB88320 if (c ^ b >> i) & 1 else 0)
    return c ^ 0xFFFFFFFF
def manchester(data, half, rnd=None, jitter=0, idle=1, phase=0.):
    """line level at each clock; `half` a bit in clocks, may be fractional; edges move by up to +-jitter clocks"""
    lev = []
    for b in bytes([0x55]*7 + [0xD5]) + data:
        for i in range(8): v = b >> i & 1; lev += [1 - v, v]
    edges = [(phase + half*k + (rnd.uniform(-jitter, jitter) if rnd else 0), v) for k, v in enumerate(lev) if k == 0 or v != lev[k-1]]
    end = phase + half*len(lev); w = []; j = -1
    for t in range(int(end) + 1):
        while j + 1 < len(edges) and edges[j+1][0] <= t: j += 1
        w.append(edges[j][1] if j >= 0 else idle)
    return w
def eth_receive(c, wave, idle):
    from asm import assemble
    w, cfg, _, lab = assemble((tm.R/"prog/eth10_rx.lem").read_text()); got = []
    def run(levels):
        for v in levels:
            c.clock(v); x = c.pop(0)
            if x is not None: got.append(x)
    run([idle]*40); run(wave); run([idle]*60); n = len(got)
    c.ctrl(0); run([idle]*8)                                         # silence: stop, patch both loops, go on
    patch = assemble("push noblock\nmov isr crc\npush noblock")[0]
    for a in ("zero", "one"):
        for i, x in enumerate(patch): c.poke(lab[a] + i, x); run([idle]*2)      # one write at a time, like the host port
    c.ctrl(1); run([idle]*12); return got[:n], got[n], got[n+1]
@pytest.mark.parametrize("n,ppm,jitter,idle", [(60, 0, 0, 1), (61, 100, 0, 1), (62, -100, 0, 0), (63, 0, .5, 1), (1514, 100, .5, 1), (64, -100, .5, 0)])
def test_eth10_rx(n, ppm, jitter, idle):
    rnd = random.Random(n + ppm)
    for pay in (bytes(rnd.randrange(256) for _ in range(n)), b"\0"*n, b"\xff"*n):
        for phase in (0., .3, .7):
            f = pay + crc32(pay).to_bytes(4, "little"); c = tm.load("eth10_rx")
            words, tail, crc = eth_receive(c, manchester(f, 3*(1 + ppm/1e6), rnd, jitter, idle, phase), idle)
            k = len(f) % 4; assert b"".join(x.to_bytes(4, "little") for x in words) + tail.to_bytes(4, "little")[4-k:] == f and crc == 0xDEBB20E3
    bad = bytearray(f); bad[7] ^= 4; assert eth_receive(tm.load("eth10_rx"), manchester(bytes(bad), 3), 1)[2] != 0xDEBB20E3
def test_eth_loopback():
    """a 60-byte frame from the engine's transmitter, which makes the FCS, to the receiver on the same chip"""
    from asm import assemble
    a, ca, chip, _ = assemble((tm.R/"prog/eth10_tx.lem").read_text()); b, cb, _, _ = assemble((tm.R/"prog/eth10_rx.lem").read_text(), origin=len(a))
    c = tm.CHIP([ca, cb]); c.imem[:len(a)+len(b)] = a + b
    for k, v in chip.items(): setattr(c, k, v)
    for e in c.eng: e.en = True
    f = bytes(random.Random(3).randrange(256) for _ in range(60)); q = [0x55555555, 0xD5555555] + [int.from_bytes(f[i:i+4], "little") for i in range(0, 60, 4)]; got = []
    for t in range(6*8*80):
        if q and c.can_push(0): c.push(0, q.pop(0))
        c.clock(c.pad_out() & 1); x = c.pop(1)
        if x is not None: got.append(x)
    assert b"".join(x.to_bytes(4, "little") for x in got) == f + crc32(f).to_bytes(4, "little")

# ---------- I2S, full duplex, against a codec that follows the ADAU1761 data sheet: LRCLK low = left, one bit of delay,
# data changes after a falling BCLK (its own output up to 25 ns later) and is sampled on the rising one
def test_i2s_duplex():
    rnd = random.Random(8); n = 40; tx = [rnd.getrandbits(32) for _ in range(n)]; adc = [rnd.getrandbits(32) for _ in range(n + 1)]
    c = tm.load("i2s", autopush=1); c.pin_oe |= 0xFF; q = list(tx); got = []; frames = []; falls = []
    b = lr = 1; bits = []; run = False; adcq = []; line = 0; change = None; lastchg = 0; out = 0; rises = []
    for t in range(n*2560 + 1500):
        if q and c.can_push(0): c.push(0, q.pop(0))
        r = c.pop(0)
        if r is not None: got.append(r)
        c.clock(line << 8); o = c.pad_out(); nb, nl, sd = o >> 3 & 1, o >> 4 & 1, o >> 2 & 1
        if (nl, sd) != out: assert not nb and t - (rises[-1] if rises else -99) >= 1, "LRCLK or data moved while BCLK was high"; out = (nl, sd); lastchg = t
        if change is not None and t >= change[0]: line = change[1]; change = None
        if nb and not b:
            rises.append(t); assert t - lastchg >= 1
            if run: bits.append(sd)
            if not nl and (lr or not run):
                if run: frames.append(bits)
                run, bits = True, []; k = len(frames); w = adc[k] if k < len(adc) else 0
                adcq = [w >> 31 - i & 1 for i in range(16)] + [0]*16 + [w >> 15 - i & 1 for i in range(16)] + [0]*16; falls.append(t)
            lr = nl
        if b and not nb and adcq: change = (t + 2, adcq.pop(0))
        b = nb
        if len(frames) == n: break
    val = lambda f: int("".join(map(str, f[:16] + f[32:48])), 2)
    assert all(len(f) == 64 and not any(f[16:32] + f[48:]) for f in frames) and [val(f) for f in frames] == tx
    assert {y - x for x, y in zip(falls, falls[1:])} == {2560} and {y - x for x, y in zip(rises, rises[1:])} == {40}
    assert got[:n - 1] == adc[:n - 1]

# ---------- SPI display with a D/C pin, SSD1306 limits: 100 ns clock period, 15 ns set-up and hold
def test_oled():
    rnd = random.Random(4); pk = [(d, [rnd.getrandbits(8) for _ in range(4*rnd.randint(1, 6))]) for d in (0, 1, 1, 0, 0, 1)]
    q = []
    for d, bs in pk: q += [d << 31 | 8*len(bs) - 1] + [int.from_bytes(bytes(bs[i:i+4]), "big") for i in range(0, len(bs), 4)]
    c = tm.load("oled"); got = []; sh = []; ps = 0; prev = None; rise = -99; moved = -99
    for t in range(40000):
        if q and rnd.random() < .02 and c.can_push(0): c.push(0, q.pop(0))
        c.clock(0); o = c.pad_out(); s, m = o >> 6 & 1, (o >> 5 & 1, o >> 8 & 1)
        if m != prev: assert t - rise >= 1 and not (s and ps); prev = m; moved = t
        if s and not ps: assert t - rise >= 6 and t - moved >= 1; rise = t; sh.append(m)
        ps = s
    assert not len(sh) % 8
    got = [(sh[i][1], int("".join(str(x[0]) for x in sh[i:i+8]), 2)) for i in range(0, len(sh), 8)]
    assert all(len({x[1] for x in sh[i:i+8]}) == 1 for i in range(0, len(sh), 8)) and got == [(d, b) for d, bs in pk for b in bs]
