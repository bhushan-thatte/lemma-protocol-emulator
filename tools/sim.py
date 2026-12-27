"""Lemma golden model: cycle-accurate, one Chip.clock() = one system clock.
Every engine register changes only on that engine's tick. All reads see pre-clock state."""
from dataclasses import dataclass, field
from isa import *

@dataclass
class Cfg:
    div: int = 1            # clocks per tick
    wrap_bot: int = 0
    wrap_top: int = 63
    start: int = 0
    side_count: int = 0     # value bits, excluding the optional-enable bit
    side_opt: int = 0
    side_dir: int = 0       # side-set drives pindirs instead of pins
    side_base: int = 0
    out_base: int = 0
    out_count: int = 1
    set_base: int = 0
    set_count: int = 1
    in_base: int = 0
    jmp_pin: int = 0
    out_right: int = 1      # 1 = LSB first
    in_right: int = 1
    autopull: int = 0
    autopush: int = 0
    pull_thr: int = 32
    push_thr: int = 32
    crc_poly: int = 0       # reflected polynomial; width is implied by its top bit
    crc_out: int = 0        # snoop every 1-bit OUT
    crc_in: int = 0         # snoop every 1-bit IN

FIFO_DEPTH = 4
def rev32(v): return int(f"{v:032b}"[::-1], 2)
def mask(n): return (1 << n) - 1

class Engine:
    def __init__(s, idx, cfg):
        s.idx, s.cfg, s.tx, s.rx, s.en = idx, cfg, [], [], False
        s.txpre = 0; s.rxpre = 99       # FIFO levels a host sees: before the last clock edge
        s.restart()
    def restart(s):
        s.pc, s.x, s.y, s.isr, s.osr = s.cfg.start, 0, 0, 0, 0
        s.icnt, s.ocnt = 0, 32
        s.crc, s.timer, s.delay, s.divc = 0, 0, 0, 0
        s.irqwait = False
        s.ir, s.bub = None, False       # prefetched instruction; None = fetch at start
        s.wake = 0                      # clocks left before the first tick after a start
        s.stalled = False
    def state(s):
        return (s.pc, s.x, s.y, s.isr, s.osr, s.icnt, s.ocnt, s.crc, s.timer, s.delay, s.irqwait,
                tuple(s.tx), tuple(s.rx))

class Chip:
    def __init__(s, cfgs):
        s.imem = [0] * IMEM
        s.eng = [Engine(i, c) for i, c in enumerate(cfgs)]
        s.pin_out = s.pin_oe = 0       # 16-bit; oe matters only for pins 0-7
        s.od_mask = 0                  # open-drain pins: writing 1 releases, 0 drives low
        s.irq = 0
        s.hset = s.hclr = 0            # host IRQ writes, sampled on the next clock
        s.sync = [0, 0]
        s.t = 0
        s.tx_overflow = False
    # ---- pads
    def pad_oe(s):  return (s.pin_oe & ~(s.od_mask & s.pin_out)) & 0xFF
    def pad_out(s): return s.pin_out & ~s.od_mask & 0x7FFF
    # ---- host side
    def push(s, e, w):
        f = s.eng[e].tx
        if len(f) >= FIFO_DEPTH: s.tx_overflow = True; return False
        f.append(w & M32); return True
    def can_push(s, e): return s.eng[e].txpre < FIFO_DEPTH and len(s.eng[e].tx) < FIFO_DEPTH
    def pop(s, e):
        f = s.eng[e].rx
        if not f or not s.eng[e].rxpre: return None
        s.eng[e].rxpre = 0              # one host pop per clock
        return f.pop(0)
    def poke(s, a, v): s.imem[a] = v         # the host rewrites one instruction
    def ctrl(s, en, restart=0, flush=0):
        """Host control word, one bit per engine. A test that sets Engine.en itself skips the two start-up clocks."""
        for i, e in enumerate(s.eng):
            if restart >> i & 1:
                e.restart(); e.wake = 2
            if flush >> i & 1: e.tx.clear(); e.rx.clear()
            e.en = bool(en >> i & 1)
    # ---- one system clock; pads = 13-bit level at input pads
    def clock(s, pads):
        inp = s.sync[1]
        s.pinw, s.dirw, s.irqs, s.irqc = [], [], 0, 0
        irq0 = s.irq
        for e in s.eng:
            e.txpre, e.rxpre = len(e.tx), len(e.rx)
            if not e.en:
                e.wake = 2; continue           # stopped: the next start fetches again
            if e.wake:                         # a start spends one clock on the fetch, one on its jump target
                if e.wake == 2: e.ir = s.imem[e.pc]
                e.wake -= 1; continue
            if e.divc == 0:
                s.tick(e, inp, irq0); e.divc = max(e.cfg.div, 1) - 1
            else: e.divc -= 1
        for m, v in s.pinw: s.pin_out = s.pin_out & ~m | v & m
        for m, v in s.dirw: s.pin_oe = s.pin_oe & ~m | v & m
        s.irq = (s.irq & ~s.irqc & ~s.hclr) | s.irqs | s.hset      # set wins
        s.sync = [pads & 0x1FFF, s.sync[0]]
        s.hset = s.hclr = 0
        s.t += 1
    @staticmethod
    def field(base, cnt, v):
        m = ((mask(cnt) << base) | (mask(cnt) << base >> 16)) & 0xFFFF
        v = v & mask(cnt)
        return m, ((v << base) | (v << base >> 16)) & 0xFFFF

    def tick(s, e, inp, irq):
        c = e.cfg
        timer1 = (e.timer + 1) & M32
        if e.delay:
            e.delay -= 1; e.timer = timer1; s.refill(e); return
        if e.bub:                              # a computed jump costs one tick to fetch its target
            e.bub = False; e.ir = s.imem[e.pc]; e.timer = timer1; s.refill(e); return
        w = s.imem[e.pc] if e.ir is None else e.ir
        op, sd, a = w >> 17, (w >> 12) & 31, w & 0xFFF
        sbits = c.side_count + c.side_opt
        dly = sd & mask(5 - sbits)
        sval = (sd >> (5 - sbits)) & mask(c.side_count)
        side = c.side_count and (not c.side_opt or sd >> 4)
        rot = ((inp >> c.in_base) | (inp << (16 - c.in_base))) & 0xFFFF
        def src(k):
            return [rot, e.x, e.y, 0, e.isr, e.osr, e.timer, e.crc][k] if k < 8 else 0
        def pins(base, cnt, v): s.pinw.append(s.field(base, cnt, v))
        def dirs(base, cnt, v): s.dirw.append(s.field(base, cnt, v))
        def crcbit(b): e.crc = (e.crc >> 1) ^ (c.crc_poly if (e.crc ^ b) & 1 else 0)
        nxt = c.wrap_bot if e.pc == c.wrap_top else (e.pc + 1) % IMEM
        stall = comp = False
        if op == JMP:
            k = a >> 6
            nb = (e.osr if c.out_right else e.osr >> 31) & 1
            t = [1, e.x == 0, e.x != 0, e.y == 0, e.y != 0, e.x != e.y, inp >> c.jmp_pin & 1,
                 e.ocnt < c.pull_thr, nb, len(e.tx) > 0][k] if k < 10 else 0
            if k == 2: e.x = (e.x - 1) & M32
            if k == 4: e.y = (e.y - 1) & M32
            if t: nxt = a & 63
        elif op == WAIT:
            pol, k, i = a >> 11, (a >> 9) & 3, a & 31
            if k == 3:
                stall = e.timer < e.y
                if not stall and pol: timer1 = (e.timer - e.y + 1) & M32   # phase-preserving
            else:
                i &= 7 if k == 2 else 15
                v = [rot >> i, inp >> i, irq >> i][k] & 1
                stall = v != pol
                if k == 2 and pol and not stall: s.irqc |= 1 << i
        elif op == IN:
            n = a & 31 or 32
            full = c.autopush and e.icnt + n >= c.push_thr
            if full and len(e.rx) >= FIFO_DEPTH: stall = True
            else:
                d = src(a >> 5 & 15) & mask(n)
                e.isr = ((e.isr >> n) | (d << (32 - n))) if c.in_right else ((e.isr << n) | d) & M32
                e.icnt = min(32, e.icnt + n)
                if n == 1 and c.crc_in: crcbit(d)
                if full: e.rx.append(e.isr); e.isr = e.icnt = 0
        elif op == OUT:
            n = a & 31 or 32; k = a >> 5 & 15
            if c.autopull and e.ocnt >= c.pull_thr: stall = True
            else:
                d = e.osr & mask(n) if c.out_right else e.osr >> (32 - n)
                e.osr = e.osr >> n if c.out_right else (e.osr << n) & M32
                e.ocnt = min(32, e.ocnt + n)
                if n == 1 and (c.crc_out or k == 7): crcbit(d)
                if   k == 0: pins(c.out_base, c.out_count, d)
                elif k == 1: e.x = d
                elif k == 2: e.y = d
                elif k == 4: e.isr = d; e.icnt = n
                elif k == 8: dirs(c.out_base, c.out_count, d)
                elif k == 9: nxt = d & 63; comp = True
        elif op == PUSHPULL:
            pull, iff, blk = a >> 11, a >> 10 & 1, a >> 9 & 1
            if pull:
                if iff and e.ocnt < c.pull_thr: pass
                elif e.tx: e.osr = e.tx.pop(0); e.ocnt = 0
                elif blk: stall = True
                else: e.osr = e.x; e.ocnt = 0
            else:
                if iff and e.icnt < c.push_thr: pass
                elif len(e.rx) < FIFO_DEPTH: e.rx.append(e.isr); e.isr = e.icnt = 0
                elif blk: stall = True
                else: e.isr = e.icnt = 0
        elif op == MOV:
            k, o, v = a >> 8, (a >> 4) & 3, src(a & 15)
            v = [v, v ^ M32, rev32(v), v][o]
            if   k == 0: pins(c.out_base, c.out_count, v)
            elif k == 1: e.x = v
            elif k == 2: e.y = v
            elif k == 4: e.isr = v; e.icnt = 0
            elif k == 5: e.osr = v; e.ocnt = 0
            elif k == 6: timer1 = v
            elif k == 7: e.crc = v
            elif k == 8: dirs(c.out_base, c.out_count, v)
            elif k == 9: nxt = v & 63; comp = True
        elif op == IRQ:
            m, i = a >> 10, a & 7
            if m == 0: s.irqs |= 1 << i
            elif m == 1: s.irqc |= 1 << i
            elif m == 3: pass
            elif not e.irqwait: s.irqs |= 1 << i; e.irqwait = True; stall = True
            elif irq >> i & 1: stall = True
            else: e.irqwait = False
        else:
            k, d = a >> 5 & 15, a & 31
            if   k == 0: pins(c.set_base, c.set_count, d)
            elif k == 8: dirs(c.set_base, c.set_count, d)
            elif k == 1: e.x = d
            elif k == 2: e.y = d
        if side:                               # after op => side-set wins on overlap
            (dirs if c.side_dir else pins)(c.side_base, c.side_count, sval)
        e.stalled = bool(stall)
        e.timer = timer1
        if not stall:
            e.pc = nxt; e.delay = dly; e.bub = comp
            e.ir = 0 if comp else s.imem[nxt]  # fetched now: later writes to this address are not seen
        else: e.ir = w
        s.refill(e)
    @staticmethod
    def refill(e):
        if e.cfg.autopull and e.ocnt >= e.cfg.pull_thr and e.tx:
            e.osr = e.tx.pop(0); e.ocnt = 0
