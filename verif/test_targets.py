"""Later programs: SPI modes 1 to 3, JTAG, and the target side of SPI and I2C. As in test_unplanned.py, the models of the
other side see only the wires, and enforce the limits of the protocol."""
import random, pytest
import test_model as tm

# ---------- SPI modes 1 to 3: a device for any clock polarity and phase, whose output moves `late` clocks after its edge
@pytest.mark.parametrize("mode,div,late", [(m, d, l) for m in (1, 2, 3) for d, l in ((2, 1), (5, 3), (60, 20))])
def test_spi_modes(mode, div, late):
    pol, pha = mode >> 1, mode & 1; rnd = random.Random(mode*100 + div)
    tx = [rnd.randrange(256) for _ in range(24)]; rep = [rnd.randrange(256) for _ in range(24)]
    c = tm.load(f"spi_mode{mode}", div=div); q = [b << 24 for b in tx]; got = []; seen = []; edges = []
    out = [b >> 7 - i & 1 for b in rep for i in range(8)]; sck = pol; mosi = 0; moved = -99
    miso = 0 if pha else out.pop(0); due = None
    for t in range(4*div*8*28 + 400):
        if q and c.can_push(0) and rnd.random() < .02: c.push(0, q.pop(0))
        c.clock(miso << 2); o = c.pad_out(); s, m = o >> 1 & 1, o & 1
        if m != mosi: mosi = m; moved = t; assert not (s == sck != pol ^ (not pha)) or not edges or t - edges[-1] >= 1
        if s != sck:
            edges.append(t); lead = s != pol
            if lead != bool(pha): assert t - moved >= div, "set-up"; seen.append(m)        # the sampling edge
            elif out: due = (t + late, out.pop(0))
        if due and t >= due[0]: miso = due[1]; due = None
        sck = s; v = c.pop(0)
        if v is not None: got.append(v)
    assert sck == pol and [int("".join(map(str, seen[i:i+8])), 2) for i in range(0, len(seen), 8)] == tx and got == rep
    assert min(b - a for a, b in zip(edges, edges[1:])) >= 2*div

# ---------- JTAG: two devices in a chain, each with the whole IEEE 1149.1 state machine
NEXT = dict(TLR=("RTI", "TLR"), RTI=("RTI", "SDR"), SDR=("CDR", "SIR"), CDR=("DR", "E1D"), DR=("DR", "E1D"), E1D=("PDR", "UDR"),
            PDR=("PDR", "E2D"), E2D=("DR", "UDR"), UDR=("RTI", "SDR"), SIR=("CIR", "TLR"), CIR=("IR", "E1I"), IR=("IR", "E1I"),
            E1I=("PIR", "UIR"), PIR=("PIR", "E2I"), E2I=("IR", "UIR"), UIR=("RTI", "SDR"))
class Tap:
    def __init__(s, idcode, irlen, idop): s.id, s.n, s.op = idcode, irlen, idop; s.st = "PDR"; s.ir = 0; s.sh = []; s.tdo = 1; s.user = 0
    def rise(s, tms, tdi):
        bits = lambda v, n: [v >> i & 1 for i in range(n)]
        if s.st == "CIR": s.sh = bits(1, s.n)
        elif s.st == "CDR": s.sh = bits(s.id, 32) if s.ir == s.op else bits(s.user, 40) if s.ir == 2 else [0]
        elif s.st in ("DR", "IR"): s.sh = s.sh[1:] + [tdi]
        elif s.st == "UIR": s.ir = sum(b << i for i, b in enumerate(s.sh))
        elif s.st == "UDR" and s.ir == 2: s.user = sum(b << i for i, b in enumerate(s.sh))
        s.st = NEXT[s.st][tms]
        if s.st == "TLR": s.ir = s.op
    def fall(s): s.tdo = s.sh[0] if s.st in ("DR", "IR") else 1
@pytest.mark.parametrize("div", [2, 7])
def test_jtag(div):
    a, b = Tap(0x4BA00477, 4, 0b1110), Tap(0x23727093, 6, 0b001001); c = tm.load("jtag", div=div); st = {"tck": 0, "pins": 0, "moved": 0, "t": 0, "edge": -99}
    def run(pairs):
        """pairs of (tms, tdi); returns the tdo bits"""
        r = []
        for i in range(0, len(pairs), 13):
            p = pairs[i:i+13]; c.push(0, len(p) - 1 | sum((tdi | tms << 1) << 5 + 2*k for k, (tms, tdi) in enumerate(p)))
            for _ in range(4*div*20):
                o = c.pad_out(); ck = o >> 2 & 1
                if o & 3 != st["pins"]: assert not ck, "TDI or TMS moved while TCK was high"; st["pins"] = o & 3; st["moved"] = st["t"]
                if ck != st["tck"]: assert st["t"] - st["edge"] >= 2*div, "TCK pulse too short"; st["edge"] = st["t"]
                if ck and not st["tck"]:
                    assert st["t"] - st["moved"] >= div; m = b.tdo; b.rise(o >> 1 & 1, a.tdo); a.rise(o >> 1 & 1, o & 1)
                if st["tck"] and not ck: a.fall(); b.fall()
                st["tck"] = ck; st["t"] += 1; c.clock(b.tdo << 3); v = c.pop(0)
                if v is not None: break
            else: raise AssertionError("no reply")
            v >>= 32 - len(p); r += [v >> k & 1 for k in range(len(p))]
        return r
    def shift(val, n, ir):
        run([(1, 0)] * (1 + ir) + [(0, 0)] * 2)
        r = run([(int(i == n-1), val >> i & 1) for i in range(n)]); run([(1, 0), (0, 0)])
        return sum(x << i for i, x in enumerate(r))
    run([(1, 1)] * 5 + [(0, 0)]); assert a.st == b.st == "RTI"
    v = shift(0, 64, 0); assert (v & 0xFFFFFFFF, v >> 32) == (0x23727093, 0x4BA00477)
    assert shift(0b0010 << 6 | 0b111111, 10, 1) == 1 << 6 | 1 and (a.ir, b.ir) == (2, 63)       # the chain's instruction lengths: 6 and 4
    x = 0xA5_1234_5678; shift(x << 1, 41, 0); assert a.user == x and shift(0, 41, 0) >> 1 == x

# ---------- SPI target. The master cuts some frames short in the middle of a byte.
@pytest.mark.parametrize("half", [10, 13, 75])
def test_spi_target(half):
    rnd = random.Random(half); c = tm.load("spi_target"); got = []; want = []; pins = 0b100; log = []
    def wait(n):
        nonlocal pins
        for _ in range(n):
            miso = c.pad_out() >> 3 & 1; oe = c.pad_oe() >> 3 & 1; log.append((pins >> 2 & 1, oe)); c.clock(pins); v = c.pop(0)
            if v is not None: got.append(v)
        return miso if oe else None
    wait(20)
    for k in range(60):
        n = rnd.randint(1, 4); tx = [rnd.randrange(256) for _ in range(n)]; rep = [rnd.randrange(256) for _ in range(n)]; cut = rnd.randrange(8*n) if k % 3 == 2 else 8*n
        have = rnd.randint(0, n)
        for b in rep[:have]: c.push(0, b << 24); wait(2)
        pins &= 0b011; wait(10); miso = []
        for i in range(cut):
            pins = tx[i >> 3] >> 7 - i % 8 & 1; pins <<= 1; m = wait(half + rnd.choice([0, 0, 1, 2, 5])); miso.append(m); pins |= 1; wait(half + rnd.choice([0, 0, 1, 2, 5])); pins &= 0b110
        wait(half); pins |= 0b100; pins &= 0b110; wait(20); c.ctrl(1, 0, 1); wait(rnd.randint(2, 40))      # the host empties the FIFOs between frames
        exp = [b if i < have else 0 for i, b in enumerate(rep)]; want += tx[:cut // 8]
        assert miso == [exp[i >> 3] >> 7 - i % 8 & 1 for i in range(cut)]
    assert got == want and len(got) > 80
    run = worst = 0
    for cs, oe in log:
        run = run + 1 if cs else 0
        if oe and cs: worst = max(worst, run)
    assert worst <= 13, f"MISO still driven {worst} clocks after CS went high"

# ---------- I2C target: a controller at 100 kHz, 400 kHz and 1 MHz, another device on the bus, and a host that takes its time
SPEED = {100: (300, 260, 270, 300), 400: (80, 40, 36, 80), 1000: (31, 17, 16, 31)}       # low, high, start hold/set-up, bus free, in 60 MHz clocks
class Bus:
    def __init__(s, c, host, khz, rnd):
        s.c, s.host, s.rnd = c, host, rnd; s.lo, s.hi, s.st, s.free = SPEED[khz]; s.sda = s.scl = 1; s.other = 1; s.t = 0; s.prev = (1, 1)
        s.stretch = 0; s.answer = None; s.mine = 1; s.moved = s.fell = -99; s.hold = 99
    def tick(s, n):
        for _ in range(n):
            oe, o = s.c.pad_oe(), s.c.pad_out(); low = oe & ~o
            b = (s.sda & s.other & (not low & 1), s.scl & (not low & 2)); s.bus = tuple(map(int, b))
            if s.prev[0] != s.bus[0] and s.prev[1] and s.bus[1] and s.quiet: raise AssertionError("the target moved SDA while SCL was high")
            if s.prev[1] and not s.bus[1]: s.fell = s.t
            mine = int(not low & 1)
            if mine != s.mine: s.mine = mine; s.moved = s.t; s.hold = min(s.hold, s.t - s.fell)
            if s.bus[1] and not s.prev[1]: assert s.t - s.moved >= 6, "less than 100 ns of set-up time"
            s.prev = s.bus; s.c.clock(s.bus[0] | s.bus[1] << 1); v = s.c.pop(0); s.t += 1
            if v is not None: assert s.answer is None; s.answer = [s.rnd.randint(1, 120), s.host(v)]
            if s.answer:
                s.answer[0] -= 1
                if not s.answer[0]: s.c.push(0, s.answer[1]); s.answer = None
    quiet = True
    def raise_scl(s):
        s.scl = 1; s.tick(1); n = 0
        while not s.bus[1]: s.tick(1); n += 1; assert n < 2000, "SCL held low for ever"
        s.stretch += n > 0
    def start(s):
        s.sda = 1; s.tick(s.lo); s.raise_scl(); s.tick(s.st); s.quiet = False; s.sda = 0; s.tick(1); s.quiet = True; s.tick(s.st); s.scl = 0; s.tick(s.rnd.choice([0, 1, 3]))
    def stop(s):
        s.sda = 0; s.tick(s.lo); s.raise_scl(); s.tick(s.st); s.quiet = False; s.sda = 1; s.tick(1); s.quiet = True; s.tick(s.free)
    def bit(s, v, other=1):
        s.sda, s.other = v, other; s.tick(s.lo); s.raise_scl(); s.tick(s.hi + s.rnd.randrange(3)); r = s.bus[0]; s.scl = 0; s.tick(s.rnd.choice([0, 0, 1, 2, 3])); s.other = 1; return r     # data may move with the clock
    def byte(s, v, other_ack=False):
        for i in range(8): assert s.bit(v >> 7 - i & 1) == v >> 7 - i & 1
        return s.bit(1, int(not other_ack))
    def read(s, ack, other=0xFF):
        v = 0
        for i in range(8): v = v << 1 | s.bit(1, other >> 7 - i & 1)
        s.bit(0 if ack else 1); return v
class Memory:
    """The host's side: a 256-byte memory at two addresses, written like a real device's firmware."""
    def __init__(s, *a): s.a, s.m, s.p, s.st, s.seen = a, {}, 0, "idle", []
    def __call__(s, w):
        if s.st == "reading":
            if w & 1: s.st = "idle"; return 0
            return 1 << 31 | s.next() << 23
        b = w & 255
        if w >> 8 & 1:
            s.seen.append(b)
            if b >> 1 not in s.a: return 1 << 31 | 1 << 29
            if b & 1: s.st = "reading"; return 1 << 30 | s.next() << 22
            s.st = "pointer"; return 0
        if s.st == "pointer": s.p, s.st = b, "writing"
        else: s.m[s.p] = b; s.p = s.p + 1 & 255
        return 0
    def next(s): v = s.m.get(s.p, 0x5A); s.p = s.p + 1 & 255; return v
@pytest.mark.parametrize("khz", [100, 400, 1000])
def test_i2c_target(khz):
    rnd = random.Random(khz); c = tm.load("i2c_target"); h = Memory(0x50, 0x68); b = Bus(c, h, khz, rnd); ref = {}
    c.eng[0].en = False; b.tick(5); b.start(); b.bit(1); b.bit(0); c.ctrl(1, 1)            # started in the middle of somebody else's transfer
    for x in (0, 1, 1, 0, 1, 0) + (1, 0, 1, 0, 0, 0, 0, 0, 0): b.bit(x)
    b.stop(); assert not h.seen and not b.stretch; c.hclr = 1; b.tick(50); c.hclr = 0
    for k in range(12 if khz == 100 else 40):
        what = rnd.choice(["write", "read", "read", "other", "absent", "nothing"]); dev = rnd.choice([0x50, 0x68]); p = rnd.randrange(256); n = rnd.randint(1, 5)
        b.start()
        if what == "write":
            d = [rnd.randrange(256) for _ in range(n)]; assert not any([b.byte(dev << 1), b.byte(p)] + [b.byte(x) for x in d])
            for i, x in enumerate(d): ref[p + i & 255] = x
        elif what == "read":
            assert not b.byte(dev << 1) and not b.byte(p); b.start(); assert not b.byte(dev << 1 | 1)
            assert [b.read(i < n - 1) for i in range(n)] == [ref.get(p + i & 255, 0x5A) for i in range(n)]
        elif what == "other":                                    # somebody else's transfer, with bytes that look like ours
            s0 = b.stretch; assert not b.byte(0x52, True); s1 = b.stretch
            for x in (0xA0, 0xA1, 0xD0): assert not b.byte(x, True)
            b.start(); assert not b.byte(0x53, True) and b.read(True, 0xA0) == 0xA0 and b.read(False, 0x00) == 0
            assert b.stretch - s1 <= 1 and s1 - s0 <= 1, "the target slowed down traffic that is not its own"
        elif what == "absent": assert b.byte(0x33 << 1)
        b.stop(); assert c.irq & 1, "STOP not reported"; c.hclr = 1; b.tick(2); c.hclr = 0
        if khz == 400 and k % 5 == 0: b.tick(500)
    assert h.m == ref and len(h.seen) > 10 and (b.stretch or khz == 100) and b.hold >= 9      # a slow bus leaves the host time enough
