import sys, random, binascii, pathlib, pytest
R = pathlib.Path(__file__).parent.parent; sys.path.insert(0, str(R/"tools"))
from isa import *; from sim import *; from asm import *
r = random.Random(7)
CHIP = Chip        # test_rtl.py swaps in a recorder that replays the same run on the RTL
def load(name, **over):
    w, cfg, chip, lab = assemble((R/"prog"/f"{name}.lem").read_text())
    for k, v in over.items(): setattr(cfg, k, v)
    c = CHIP([cfg, Cfg()]); c.imem[:len(w)] = w
    for k, v in chip.items(): setattr(c, k, v)
    c.eng[0].en = True
    return c
# ---------- independent decoders: they see only pin waveforms
def uart_wave(data, bit, gap=0):
    o = [1]*int(bit*3)
    edges = []
    for b in data:
        for x in [0]+[b>>i&1 for i in range(8)]+[1]: edges.append(x)
        edges += [1]*gap
    n = int(len(edges)*bit)
    return o + [edges[min(int(i/bit), len(edges)-1)] for i in range(n)] + [1]*int(bit*3)
def uart_decode(w, bit):
    out, i = [], 1
    while i < len(w):
        if w[i-1] == 1 and w[i] == 0:
            s = [w[int(i+bit*(k+.5))] for k in range(10)]
            assert s[0] == 0 and s[9] == 1
            out.append(sum(s[k+1] << k for k in range(8))); i = int(i+bit*9.5)
        i += 1
    return out

@pytest.mark.parametrize("div", [1, 3, 65])
def test_uart_tx(div):
    random.seed(div); data = [0, 255, 0x55] + [random.randrange(256) for _ in range(9)]
    c = load("uart_tx", div=div); q = list(data); w = []
    for _ in range(8*div*10*(len(data)+1)):
        if q and c.can_push(0): c.push(0, q.pop(0))
        c.clock(0); w.append(c.pad_out() & 1)
    assert uart_decode(w, 8*div) == data
    # back-to-back bytes are exactly 10 bits apart: no jitter
    e = [i for i in range(1, len(w)) if w[i] != w[i-1]]
    assert all((x-e[0]) % (8*div) == 0 for x in e)

@pytest.mark.parametrize("err", [-0.03, 0, 0.03])
def test_uart_rx(err):
    data = [r.randrange(256) for _ in range(200)]
    c = load("uart_rx", div=4); got = []
    for p in uart_wave(data, 32*(1+err)):
        c.clock(p); v = c.pop(0)
        if v is not None: got.append(v >> 24)
    assert got == data and c.irq == 0

def test_uart_framing_error():
    c = load("uart_rx", div=4)
    for p in [1]*50 + [0]*400 + [1]*100: c.clock(p)
    assert c.irq == 1 and c.pop(0) is None

@pytest.mark.parametrize("bit", [24, 27.3, 65.1, 260.4, 520.8, 6250])
def test_autobaud(bit):
    data = [r.randrange(256) for _ in range(12)]
    c = load("uart_autobaud_rx"); got = []
    for p in uart_wave([0x55]+data, bit):
        c.clock(p); v = c.pop(0)
        if v is not None: got.append(v)
    assert abs(got[0]-bit) <= 1
    assert [v >> 24 for v in got[1:]] == data

@pytest.mark.parametrize("div", [1, 2, 7])
def test_spi(div):
    rnd = random.Random(div); tx = [rnd.randrange(256) for _ in range(16)]; rep = [rnd.randrange(256) for _ in range(16)]
    c = load("spi_master", div=div); q = [b << 24 for b in tx]; got = []
    bits = [b >> (7-i) & 1 for b in rep for i in range(8)]; seen = []; sck = 0
    for _ in range(4*div*8*17+40):
        if q and c.can_push(0): c.push(0, q.pop(0))
        o = c.pad_out(); s = o >> 1 & 1
        if s and not sck: seen.append(o & 1)          # slave samples on rise
        if sck and not s: bits.pop(0)                 # slave shifts on fall
        sck = s
        c.clock((bits[0] if bits else 0) << 2); v = c.pop(0)
        if v is not None: got.append(v)
    assert [sum(seen[i*8+k] << (7-k) for k in range(8)) for i in range(16)] == tx
    assert got[:16] == rep

class I2CDev:
    """Register-file target at 0x50, bus-level, optional clock stretching."""
    def __init__(s, stretch=0):
        s.mem = {}; s.sda = s.scl = 1; s.p = (1, 1); s.st = "idle"; s.str = stretch; s.hold = 0; s.log = []; s.t = 0; s.edges = []
    def step(s, sda, scl):
        s.t += 1; p, s.p = s.p, (sda, scl)
        if s.hold: s.hold -= 1; s.scl = int(s.hold == 0)
        if p[1] != scl: s.edges.append((s.t, scl))
        if p[1] and scl and p[0] != sda:
            s.st, s.n, s.b = ("addr", 0, 0) if not sda else ("idle", 0, 0); s.log.append("P" if sda else "S"); s.sda = 1; return
        if s.st == "idle": return
        if not p[1] and scl:
            if s.n < 8: s.b = s.b << 1 | sda
            else: s.nack = sda
            s.n += 1
        if p[1] and not scl:
            if s.str: s.hold = s.str; s.scl = 0
            if s.n == 8:
                if s.st == "addr": s.rd = s.b & 1; s.ok = s.b >> 1 == 0x50; s.sda = int(not s.ok); s.first = True
                elif s.st == "wr":
                    s.sda = 0
                    if s.first: s.ptr = s.b; s.first = False
                    else: s.mem[s.ptr] = s.b; s.ptr += 1
                else: s.sda = 1
            elif s.n == 9:
                s.n = s.b = 0; s.sda = 1
                if s.st == "addr": s.st = ("rd" if s.rd else "wr") if s.ok else "idle"
                elif s.st == "rd" and s.nack: s.st = "idle"
                if s.st == "rd": s.out = s.mem[s.ptr]; s.ptr += 1
            if s.st == "rd" and s.n < 8: s.sda = s.out >> (7-s.n) & 1

@pytest.mark.parametrize("stretch", [0, 200])
def test_i2c(stretch):
    c = load("i2c_master", div=8); d = I2CDev(stretch)
    def w(byte, start=0, stop=0, ack=1): return start << 31 | stop << 30 | byte << 22 | ack << 21
    q = [w(0xA0, 1), w(0x10), w(0xDE), w(0xAD, stop=1),
         w(0xA0, 1), w(0x10), w(0xA1, 1), w(0xFF, ack=0), w(0xFF, stop=1), w(0x42, 1, 1)]
    n = len(q); got = []
    for _ in range(200000):
        if q and c.can_push(0): c.push(0, q.pop(0))
        oe, o = c.pad_oe(), c.pad_out(); low = oe & ~o
        sda, scl = int(not low & 1) & d.sda, int(not low & 2) & d.scl
        d.step(sda, scl); c.clock(sda | scl << 1); v = c.pop(0)
        if v is not None: got.append((v >> 1, v & 1))
    assert len(got) == n and d.mem == {0x10: 0xDE, 0x11: 0xAD}
    assert got[7] == (0xDE, 0) and got[8] == (0xAD, 1)
    assert [a for _, a in got[:7]] == [0]*7 and got[9][1] == 1      # absent device NACKs
    assert "".join(d.log) == "SPSSPSP"
    if not stretch:
        hi = [b[0]-a[0] for a, b in zip(d.edges, d.edges[1:]) if a[1]]; lo = [b[0]-a[0] for a, b in zip(d.edges, d.edges[1:]) if not a[1]]
        print("clocks: min high", min(hi), "min low", min(lo))
        assert min(lo)/60 >= 1.3 and min(hi)/60 >= 0.6              # 400 kHz fast-mode limits, us at 60 MHz

def crc_ref(data, poly, init, xor):
    c = init
    for b in data:
        c ^= b
        for _ in range(8): c = c >> 1 ^ (poly if c & 1 else 0)
    return c ^ xor

def test_usb_ls():
    for pay in ([0x00]*8, [0xFF]*8, [0x7E, 0xFC, 0xFF, 0x3F, 1, 2, 3, 0xFF], [0xFF, 0xFF, 0xFC]):
        crc = crc_ref(pay, 0xA001, 0xFFFF, 0xFFFF); pkt = [0x80, 0xC3]+pay+[crc & 255, crc >> 8]
        c = load("usb_ls_tx", div=5); q = list(pkt); w = []
        for _ in range(40*(len(pkt)*8+40)):
            if q and c.can_push(0): c.push(0, q.pop(0))
            c.clock(0); w.append(c.pad_out() & 3 if c.pad_oe() & 3 == 3 else None)
        i = next(k for k, v in enumerate(w) if v == 1)          # first K
        ch = [k for k in range(i, len(w)) if w[k] != w[k-1]]
        assert all((k-i) % 40 == 0 for k in ch), "edge jitter"
        s = [w[i+20+40*k] for k in range((len(w)-i-20)//40)]
        e = s.index(0); assert s[e:e+4] == [0, 0, 2, None]
        prev, ones, bits = 2, 0, []
        for v in s[:e]:
            b = int(v == prev); prev = v
            if ones == 6: assert b == 0; ones = 0; continue
            ones = ones+1 if b else 0; bits.append(b)
        assert [sum(bits[8*k+j] << j for j in range(8)) for k in range(len(bits)//8)] == pkt

def eth(frame, clk_per_word):
    f = frame + bytes(-len(frame) % 4)
    ws = [0x55555555, 0xD5555555]+[int.from_bytes(f[i:i+4], "little") for i in range(0, len(f), 4)]
    c = load("eth10_tx"); 
    for x in ws[:4]: c.push(0, x)
    ws = ws[4:]; w = []; nxt = clk_per_word
    for t in range(6*(len(f)*8+64+32)+400):
        if ws and t >= nxt: c.push(0, ws.pop(0)); nxt += clk_per_word
        c.clock(0); w.append(c.pad_out() & 1)
    i = w.index(1)-0                                            # bit 0 is 1: low half is invisible
    i -= 3; s = []
    k = i
    while k+6 <= len(w):
        a, b = w[k:k+3] if k >= 0 else [0]*3, w[k+3:k+6]
        if len(set(a)) > 1 or len(set(b)) > 1 or a[0] == b[0]: break
        s.append(b[0]); k += 6
    by = [sum(s[8*n+j] << j for j in range(8)) for n in range(len(s)//8)]
    return bytes(by), f, c.tx_overflow
def test_ethernet():
    fr = bytes(r.randrange(256) for _ in range(60))
    got, f, ovf = eth(fr, 192)
    assert not ovf and got[:8] == b"\x55"*7+b"\xd5" and got[8:-4] == f
    assert int.from_bytes(got[-4:], "little") == binascii.crc32(f)

@pytest.mark.parametrize("name,poly,init,xor,check", [
    ("CRC-32", 0xEDB88320, 0xFFFFFFFF, 0xFFFFFFFF, 0xCBF43926), ("CRC-16/USB", 0xA001, 0xFFFF, 0xFFFF, 0xB4C8),
    ("CRC-5/USB", 0x14, 0x1F, 0x1F, 0x19), ("CRC-8/MAXIM", 0x8C, 0, 0, 0xA1)])
def test_crc_unit(name, poly, init, xor, check):
    wd, cfg, _, _ = assemble(".cfg autopull 1\n.cfg pull_thr 8\n out crc 1")
    cfg.crc_poly = poly; c = Chip([cfg]); c.imem[0] = wd[0]; e = c.eng[0]; e.en = True; e.crc = init
    q = list(b"123456789")
    for _ in range(120):
        if q and len(e.tx) < 4: c.push(0, q.pop(0))
        c.clock(0)
    assert e.crc ^ xor == check

def test_msb_first_crc():      # CAN CRC-15 and SMBus PEC: same unit, mirrored register
    for wid, poly, check in ((15, 0x4599, 0x059E), (8, 0x07, 0xF4)):
        r = lambda v: int(f"{v:0{wid}b}"[::-1], 2)
        wd, cfg, _, _ = assemble(".cfg autopull 1\n.cfg pull_thr 8\n.cfg out_right 0\n out crc 1")
        cfg.crc_poly = r(poly); c = Chip([cfg]); c.imem[0] = wd[0]; e = c.eng[0]; e.en = True
        q = [b << 24 for b in b"123456789"]
        for _ in range(120):
            if q and len(e.tx) < 4: c.push(0, q.pop(0))
            c.clock(0)
        assert r(e.crc) == check

def test_asm_roundtrip():      # every legal opcode/operand, every side-set layout
    n = 0
    for sc, so in ((0, 0), (1, 0), (1, 1), (2, 1), (5, 0)):
        text, want = [], []
        for hi in range(8):
            for a in range(4096):
                for sd in (0, 9, 31):
                    if so and not sd >> 4 and sd >> (5-sc-so): continue
                    w = hi << 17 | sd << 12 | a
                    if legal(w): text.append(disasm(w, sc, so)); want.append(w)
        hdr = f".side_set {sc} {'opt' if so else ''}\n" if sc else ""
        for i in range(0, len(text), 64):
            assert assemble(hdr+"\n".join(text[i:i+64]))[0] == want[i:i+64]
        n += len(want)
    print("round-tripped", n)

@pytest.mark.parametrize("bad", ["out crc 8", "set x 32", "jmp nowhere", "mov timer pc", "wait 1 irq 9", "foo", "nop [32]", "in pins 33", "out osr 1"])
def test_asm_rejects(bad):
    with pytest.raises(AsmError): assemble(bad)

def test_tick_dilation():      # Lemma T on the model: divider d == divider 1 with inputs held d clocks
    rnd = random.Random(3)
    legalw = [w for w in (rnd.randrange(1 << 20) for _ in range(60000)) if legal(w)]
    for trial in range(60):
        d = rnd.choice([2, 3, 5]); prog = [rnd.choice(legalw) for _ in range(64)]
        kw = dict(side_count=rnd.randrange(3), side_opt=rnd.randrange(2), out_count=3, set_count=2, in_base=rnd.randrange(8), out_right=rnd.randrange(2), in_right=rnd.randrange(2), autopush=rnd.randrange(2), autopull=rnd.randrange(2), pull_thr=rnd.randrange(1, 33), push_thr=rnd.randrange(1, 33), crc_poly=rnd.getrandbits(32), crc_out=1, crc_in=1)
        a, b = Chip([Cfg(**kw)]), Chip([Cfg(div=d, **kw)])
        for c in (a, b): c.imem = prog; c.eng[0].en = True; c.eng[0].tx = [1, 2, 3, 4]
        for k in range(200):
            v = rnd.getrandbits(13); a.sync = [v, v]; b.sync = [v, v]
            a.clock(v)
            for _ in range(d): b.clock(v)
            assert a.eng[0].state() == b.eng[0].state() and (a.pin_out, a.pin_oe, a.irq) == (b.pin_out, b.pin_oe, b.irq)
