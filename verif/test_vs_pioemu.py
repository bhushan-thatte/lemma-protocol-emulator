"""Cross-check against rp2040-pio-emulator, an independent project. Random programs over the shared
subset are translated to RP2040 encodings; pins, X, Y and PC must match on every cycle."""
import sys, random, pathlib, itertools
sys.path.insert(0, str(pathlib.Path(__file__).parent.parent/"tools"))
from isa import *; from sim import *
import pioemu
from collections import deque
def gen(rnd):
    d = rnd.randrange(4) if rnd.random() < .3 else 0
    sd = rnd.randrange(4); k = rnd.randrange(5); L5 = sd << 3 | d
    if k == 0:
        c = rnd.randrange(7); a = rnd.randrange(32); return JMP << 17 | L5 << 12 | c << 6 | a, 0 << 13 | L5 << 8 | c << 5 | a
    if k == 1:
        s, ps = rnd.choice([(0, 0), (1, 1), (2, 2), (3, 3), (4, 6), (5, 7)]); n = rnd.randrange(1, 33)
        return IN << 17 | L5 << 12 | s << 5 | n & 31, 2 << 13 | L5 << 8 | ps << 5 | n & 31
    if k == 2:
        s, ps = rnd.choice([(0, 0), (1, 1), (2, 2), (3, 3)]); n = rnd.randrange(1, 33)
        return OUT << 17 | L5 << 12 | s << 5 | n & 31, 3 << 13 | L5 << 8 | ps << 5 | n & 31
    if k == 3:
        s, ps = rnd.choice([(0, 0), (1, 1), (2, 2), (3, 3), (4, 6), (5, 7)]); o = rnd.randrange(2)   # pioemu lacks bit-reverse
        t, pt = rnd.choice([(1, 1), (2, 2), (4, 6), (5, 7)])   # and ignores OUT mapping on mov pins
        return MOV << 17 | L5 << 12 | t << 8 | o << 4 | s, 5 << 13 | L5 << 8 | pt << 5 | o << 3 | ps
    t, pt = rnd.choice([(0, 0), (1, 1), (2, 2)]); v = rnd.randrange(32)
    return SET << 17 | L5 << 12 | t << 5 | v, 7 << 13 | L5 << 8 | pt << 5 | v
def test_lockstep():
    rnd = random.Random(11); cyc = 0
    for trial in range(400):
        prog = [gen(rnd) for _ in range(32)]; r, l = rnd.randrange(2), rnd.randrange(2); seen = 0
        jp = rnd.randrange(8, 13); ins = [rnd.getrandbits(5) << 8 for _ in range(200)]
        c = Chip([Cfg(side_count=2, side_base=6, out_base=0, out_count=4, set_base=2, set_count=4, out_right=r, in_right=l, wrap_top=31, jmp_pin=jp)])
        c.imem = [a for a, _ in prog] + [0]*32; e = c.eng[0]; e.en = True
        # pioemu reads pads with no synchronizer and sees driven pins, so present the same view here
        def upto(t):
            while c.t < t: v = c.pin_out & 0xFF | ins[c.t]; c.sync = [v, v]; c.clock(v)
        def src(clk: int) -> int: return ins[clk]
        g = pioemu.emulate([p for _, p in prog], stop_when=lambda op, s: s.clock >= 150, input_source=src, initial_state=pioemu.State(pin_directions=0xFF),
            out_base=0, out_count=4, set_base=2, set_count=4, side_set_base=6, side_set_count=2, jmp_pin=jp,
            shift_osr_right=bool(r), shift_isr_right=bool(l), wrap_target=0, wrap_top=31)
        for before, after in g:
            upto(after.clock)
            m = (e.x, e.y, e.pc, e.isr, e.osr, c.pin_out & 0xFF); q = (after.x_register, after.y_register, after.program_counter, after.input_shift_register.contents, after.output_shift_register.contents, after.pin_values & 0xFF)
            assert m == q, (trial, after.clock, m, q, hex(prog[before.program_counter][1]))
            cyc += 1
    print("instructions compared", cyc)

def test_mov_pins_mapping_and_reverse():
    c = Chip([Cfg(out_base=14, out_count=4)]); e = c.eng[0]; e.en = True; e.x = 0xD0000000
    c.imem[0] = MOV << 17 | 0 << 8 | 2 << 4 | 1             # mov pins ::x, wrapping past pin 15
    c.pin_out = 0x0FFC; c.clock(0)
    assert c.pin_out == 0x0FFC & ~0xC003 | 0xC002           # reversed D = 1011: pins 14,15 = 1 1; pins 0,1 = 0 1
