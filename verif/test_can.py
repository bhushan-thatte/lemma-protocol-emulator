"""CAN: can_rx and can_tx together as one node, on a bus with independent nodes that have their own clocks.
The reference node below is written from the CAN 2.0 rules and shares nothing with the firmware but the wire."""
import pathlib, random, pytest
import test_model as tm
from asm import assemble
R = pathlib.Path(__file__).resolve().parent.parent

# ---------- frames
def crc15(bits):
    c = 0
    for b in bits: c = (c << 1 ^ (0x4599 if (c >> 14 & 1) ^ b else 0)) & 0x7FFF
    return c
def num(v, n): return [v >> n - 1 - i & 1 for i in range(n)]
def frame(ident, data, ext=False, rtr=None):
    """unstuffed bits from the start bit to the end of the CRC; rtr: asked-for length of a remote frame"""
    r, n = int(rtr is not None), len(data) if rtr is None else rtr
    h = [0] + (num(ident >> 18, 11) + [1, 1] + num(ident & 0x3FFFF, 18) + [r, 0, 0] if ext else num(ident, 11) + [r, 0, 0]) + num(n, 4)
    b = h + [x for d in data for x in num(d, 8)]; return b + num(crc15(b), 15)
def stuff(bits):
    o, run, last = [], 0, None
    for b in bits:
        o.append(b); run = run + 1 if b == last else 1; last = b
        if run == 5: last = 1 - b; o.append(last); run = 1
    return o
def length(u):
    """total unstuffed bits of a frame, or None while its length field has not arrived"""
    if len(u) < 14: return None
    at = 35 if u[13] else 15
    if len(u) < at + 4: return None
    rtr = u[32] if u[13] else u[12]; n = min(8, int("".join(map(str, u[at:at+4])), 2)); return at + 4 + 15 + (0 if rtr else 8*n)

class Node:
    """A CAN controller. `bit` is its bit time in chip clocks (a fraction is fine), so its clock can be off."""
    def __init__(s, bit, rnd): s.bit, s.rnd = bit, rnd; s.drive = 1; s.ph = 0.; s.last = 1; s.idle = 0; s.on = False; s.q = []; s.got = []; s.log = []; s.tx = None; s.sampled = False; s.bus_at = 1; s.wait = False
    def begin(s): s.on = True; s.u = []; s.run = 0; s.prev = None; s.i = 0; s.tail = None; s.sent = s.tx is not None
    def step(s, bus):
        fall = s.last and not bus; s.last = bus; s.ph += 1
        if fall and not s.on and s.idle >= 11 and not s.tx: s.begin(); s.ph = 0.; s.sampled = False      # hard synchronisation
        elif fall and s.on and s.bus_at:                                    # resynchronisation, at most 15 % of a bit at a time
            e = s.ph if s.ph < s.bit/2 else s.ph - s.bit
            if not (s.sent and s.drive == 0 and e > 0): s.ph -= max(-.15*s.bit, min(.15*s.bit, e))
        if not s.sampled and s.ph >= .75*s.bit: s.sampled = True; s.sample(bus)
        if s.ph >= s.bit: s.ph -= s.bit; s.sampled = False; s.next()
    def next(s):
        if not s.on:
            if s.q and s.idle >= 11: s.tx = s.q.pop(0); s.wire = stuff(s.tx["bits"]) + [1]*10 if "wire" not in s.tx else s.tx["wire"]; s.begin(); s.drive = 0
            return
        s.i += 1
        if s.sent: s.drive = s.wire[s.i] if s.i < len(s.wire) else 1
        else: s.drive = 0 if s.tail == 1 and s.good else 1                  # acknowledge slot
    def sample(s, b):
        s.bus_at = b
        if not s.on: s.idle = s.idle + 1 if b else 0; return
        if s.sent and s.drive and not b and s.tail is None: s.sent = False; s.log.append("lost"); s.q.insert(0, s.tx); s.tx = None
        if s.tail is None:
            if s.run == 5:
                if b == s.prev: return s.end("stuff error")
                s.prev, s.run = b, 1
                if len(s.u) == length(s.u): s.tail = 0; s.good = crc15(s.u) == 0
                return
            s.run = s.run + 1 if b == s.prev else 1; s.prev = b; s.u.append(b)
            if len(s.u) == length(s.u) and s.run < 5: s.tail = 0; s.good = crc15(s.u) == 0
            return
        s.tail += 1                                                         # 1 delimiter, 2 acknowledge, 3 delimiter, 4 to 10 end of frame
        if s.tail == 2:
            if s.sent: s.log.append("acked" if not b else "not acked")
        elif not b: return s.end(f"form error in place {s.tail}")
        if s.tail == 10: s.end("ok" if s.good else "crc error"); s.idle = 8          # acknowledge delimiter and end of frame
    def end(s, why):
        if not s.sent: s.got.append((why, list(s.u)))
        elif why != "ok": s.log.append(why)
        s.on = s.sent = False; s.tx = None; s.drive = 1; s.idle = 0

SLOW = 180               # 3 us at 60 MHz
class Host:
    """What a microcontroller next to the chip does: queue frames, ask for the next piece of a frame in time, collect results."""
    def __init__(s, c, rnd): s.c, s.rnd = c, rnd; s.got = []; s.sent = []; s.todo = []; s.busy = None; s.fresh(); s.wake = 0; s.pend = []
    def fresh(s): s.u = []; s.want = 32; s.total = None; s.need = [32]; s.last = False; s.fin = None
    def send(s, bits): s.todo.append(bits)
    def ask(s, n, last=False): s.need.append(n); s.want += n; s.last = last
    def step(s):
        c = s.c
        s.wake -= 1
        if s.wake < 0:                                                      # it looks every now and then, at most SLOW clocks apart
            s.wake = s.rnd.randint(1, SLOW)
            if s.need and c.can_push(0): c.push(0, ~(s.need.pop(0) - 1) & 0xFFFFFFFF)
            if s.pend and c.can_push(1): c.push(1, s.pend.pop(0))
            if s.todo and not s.busy:
                b = s.busy = s.todo[0]; w = stuff(b); p = w + [1]*64
                s.pend = [len(w) - 1] + [int("".join(map(str, p[i:i+32])), 2) for i in range(0, 32*(len(w)//32 + 1), 32)]
            v = c.pop(1)
            if v is not None:
                if v == 0xFFFFFFFF: s.sent.append("lost"); s.busy = None    # try again when the bus is free
                else: s.sent.append(("not acked", "acked")[v == 0]); s.todo.pop(0); s.busy = None
            v = c.pop(0)
            if v is None: return
            if v == 0xFFFFFFFF: s.got.append(("stuff error", s.u)); c.ctrl(3, 0, 1); s.fresh(); return
            if s.fin is not None and len(s.u)//8 == s.fin//8:
                s.got.append((s.good if v == (0x4CD1 if s.good == "own" else 0) else "crc error", s.u)); s.fresh(); return
            s.u += num(v, 8)
            if not s.last:
                n = length(s.u); own = s.busy is not None and s.u == s.busy[:len(s.u)]      # our own frame, and not beaten so far
                if len(s.u) == 16 and s.u[13]: s.ask(16)                     # an extended frame says its length later
                elif n is not None: s.fin = n + own; s.good = "own" if own else "ok"; s.ask(s.fin - s.want, True)

def world(div, rnd, *nodes):
    rx, a, ch, _ = assemble((R/"prog/can_rx.lem").read_text()); tx, b, _, _ = assemble((R/"prog/can_tx.lem").read_text(), origin=46)
    a.div = b.div = div; c = tm.CHIP([a, b]); c.imem[:46] = rx; c.imem[46:64] = tx; assert len(rx) + len(tx) == 64
    c.pin_out, c.pin_oe = ch["pin_out"], ch["pin_oe"]; c.eng[0].en = c.eng[1].en = True; h = Host(c, rnd); w = type("W", (), {})(); w.wave = []
    noise = random.Random(0)                                                # on every pin that is not RXD
    def run(clocks, until=lambda: False):
        for t in range(clocks):
            tx = c.pad_out() & 1; bus = tx
            for n in nodes: bus &= n.drive
            h.step(); c.clock(bus << 1 | noise.getrandbits(11) << 2 | noise.getrandbits(1)); w.wave.append((bus, tx))
            for n in nodes: n.step(bus)
            if t % 64 == 0 and until(): return
        w.timeout = not until()
    return h, run, w
def some(rnd):
    ext = rnd.random() < .5; ident = rnd.choice([0, (1 << 29) - 1 if ext else 0x7EF, rnd.getrandbits(29 if ext else 11), rnd.getrandbits(29 if ext else 11)])
    n = rnd.randint(0, 8); d = [rnd.choice([0, 255, rnd.getrandbits(8), rnd.getrandbits(8)]) for _ in range(n)]
    return frame(ident, [], ext, rnd.randint(0, 8)) if rnd.random() < .15 else frame(ident, d, ext)

def test_reference_crc():
    assert crc15([x for b in b"123456789" for x in num(b, 8)]) == 0x059E    # the published check value of CRC-15/CAN
@pytest.mark.parametrize("div,off", [(4, 0), (4, .01), (4, -.01), (2, .005), (2, -.005), (8, .01)])
def test_receive(div, off):
    rnd = random.Random(int(div*1000 + off*1000)); a = Node(30*div*(1 + off), rnd); h, run, w = world(div, rnd, a); fs = [some(rnd) for _ in range(14)]
    a.q = [dict(bits=f) for f in fs]; run(30*div*170*len(fs), lambda: len(h.got) == len(fs) and not a.on)
    assert [x[0] for x in h.got] == ["ok"]*len(fs) and all(u == f[:len(u)] and len(f) - len(u) < 8 for (_, u), f in zip(h.got, fs))
    assert a.log == ["acked"]*len(fs)
@pytest.mark.parametrize("div,off", [(4, 0), (4, .01), (4, -.01), (2, .005), (2, -.005)])
def test_transmit(div, off):
    rnd = random.Random(int(div*77 + off*1000)); b = Node(30*div*(1 + off), rnd); h, run, w = world(div, rnd, b); fs = [some(rnd) for _ in range(14)]
    for f in fs: h.send(f)
    run(30*div*190*len(fs), lambda: len(h.sent) == len(fs) and len(b.got) == len(fs) and len(h.got) == len(fs))
    assert b.got == [("ok", f) for f in fs] and h.sent == ["acked"]*len(fs) and [x[0] for x in h.got] == ["own"]*len(fs)
    edges = [i for i in range(1, len(w.wave)) if w.wave[i][1] != w.wave[i-1][1]]                 # every bit exactly 30 ticks
    inside = [y - x for x, y in zip(edges, edges[1:]) if y - x <= 5*30*div]; assert inside and all(d % (30*div) == 0 for d in inside)
def test_every_word_boundary():
    """Frames whose stuffed length is 2 or 1 bits short of a multiple of 32, exact, or one bit over: the last word is nearly full, exactly full, or just begun."""
    rnd = random.Random(4); b = Node(60, rnd); h, run, w = world(2, rnd, b); want = {30, 31, 0, 1}; fs = []
    while len(fs) < 24:
        f = some(rnd)
        if len(stuff(f)) % 32 == sorted(want)[len(fs) % 4]: fs.append(f)
    for f in fs: h.send(f)
    run(60*190*24, lambda: len(h.sent) == 24 and len(b.got) == 24 and len(h.got) == 24)
    assert b.got == [("ok", f) for f in fs] and h.sent == ["acked"]*24
def test_nobody_answers():
    rnd = random.Random(1); h, run, w = world(4, rnd); h.send(frame(0x123, [1, 2, 3])); run(60000, lambda: len(h.sent) == 1 and len(h.got) == 1)
    assert h.sent == ["not acked"] and h.got[0][0] == "own"
def test_errors():
    """Broken frames are reported and never acknowledged, and the next good one is received."""
    rnd = random.Random(3); a = Node(120, rnd); h, run, w = world(4, rnd, a); want = []
    for k in range(24):
        f = some(rnd)
        if k % 3 == 0: i = rnd.randrange(len(f) - 15, len(f)); f = f[:i] + [1 - f[i]] + f[i+1:]; a.q.append(dict(bits=f)); want.append("crc error")
        elif k % 3 == 1: x = stuff(f); i = rnd.randrange(5, 30); x = x[:i] + [x[i-1]]*6 + [1]*20; a.q.append(dict(bits=f, wire=x)); want.append("stuff error")
        else: a.q.append(dict(bits=f)); want.append("ok")
    run(120*190*24, lambda: len(h.got) == 24 and not a.on and not a.q); assert [x[0] for x in h.got] == want and [x for x in a.log if x == "acked"] == ["acked"]*8
def test_arbitration():
    """Two nodes start together again and again. The lower identifier must get through undamaged, and the loser tries again."""
    rnd = random.Random(9); a, b = Node(120.3, rnd), Node(119.8, rnd); h, run, w = world(4, rnd, a, b); mine, theirs = [], []
    for k in range(30):
        base = rnd.getrandbits(11); near = base ^ 1 << rnd.randrange(11); f, g = frame(base, [k, rnd.getrandbits(8)]), frame(near, [100 + k])
        h.send(f); a.q.append(dict(bits=g)); mine.append(f); theirs.append(g)
    run(120*190*75, lambda: h.sent.count("acked") == 30 and a.log.count("acked") == 30 and not b.on and len(h.got) >= 60)
    ok = [u for why, u in b.got if why == "ok"]; assert len(b.got) == 60 and sorted(ok) == sorted(mine + theirs)      # a silent listener saw every frame whole
    assert h.sent.count("lost") >= 5 and a.log.count("lost") >= 5, (h.sent.count("lost"), a.log.count("lost"))
    assert sorted(x[0] for x in h.got) == ["ok"]*30 + ["own"]*30
