"""Recorder: a Chip that logs every host action and the full state after every clock, then
replays the log on the Verilated RTL. Host actions made between clocks land on the previous edge."""
import struct, subprocess, pathlib, sys
R = pathlib.Path(__file__).parent.parent; sys.path.insert(0, str(R/"tools"))
from sim import *
BIN = R/"rtl_tb/obj/lockstep"
def build(src=R/"src", out=R/"rtl_tb/obj", opt="-O2"):
    r = subprocess.run(["verilator", "--cc", "--exe", "--build", "-Wno-fatal", "-Wno-WIDTH", f"-I{src}", "--top-module", "tb_core", "-CFLAGS", opt, "-Mdir", str(out), "-o", "lockstep",
        str(R/"rtl_tb/tb_core.v"), str(src/"lemma_core.v"), str(src/"lemma_arith.v"), str(R/"rtl_tb/lockstep.cpp")], capture_output=True, text=True)
    assert r.returncode == 0, r.stderr[-2000:]
def cfgwords(c):
    return [c.div, c.wrap_bot | c.wrap_top << 8 | c.start << 16,
        c.out_base | c.out_count << 4 | c.set_base << 8 | c.set_count << 12 | c.side_base << 16 | c.side_count << 20 | c.side_opt << 23 | c.side_dir << 24 | c.in_base << 28,
        c.jmp_pin | (c.pull_thr & 31) << 4 | (c.push_thr & 31) << 9 | c.out_right << 16 | c.in_right << 17 | c.autopull << 18 | c.autopush << 19 | c.crc_out << 20 | c.crc_in << 21, c.crc_poly]
class Rec(Chip):
    log = bytearray()
    cold = False                        # True: enable straight after reset, with no restart command
    def __init__(s, cfgs): super().__init__(cfgs); s.pend = None; s.began = False; s.act = [0]*6
    def w(s, *v): Rec.log += struct.pack(f"<{len(v)}I", *v)
    def snap(s):
        o = []
        for e in s.eng:
            o += [e.pc, e.x, e.y, e.isr, e.osr, e.icnt, e.ocnt, e.crc, e.timer, e.delay, (s.imem[e.pc] if e.ir is None else e.ir) << 12 | e.bub << 2 | e.stalled << 1 | e.irqwait, len(e.tx), len(e.rx), e.rx[0] if e.rx else 0]
        return o + [s.irq << 16 | s.pad_out(), s.pad_oe()]
    def push(s, e, v):
        ok = super().push(e, v)
        if s.began and ok: assert not s.act[0]; s.act[0] = 1 << e; s.act[1] = v
        return ok
    def pop(s, e):
        v = super().pop(e)
        if v is not None: s.act[2] |= 1 << e
        return v
    def abuse(s, e, v):
        """Host pushes and pops with no regard for FIFO levels; illegal ones must be ignored."""
        if not s.act[0]:
            s.act[0] = 1 << e; s.act[1] = v
            if s.eng[e].txpre < FIFO_DEPTH: s.eng[e].tx.append(v & M32)
        if not s.act[2]: s.act[2] = 1 << e; Chip.pop(s, e)
    def poke(s, a, v):
        """Host rewrites one instruction while engines run."""
        s.imem[a] = v; s.act[5] = 1 << 31 | a << 24 | v
    def ctrl(s, en, restart=0, flush=0):
        for i, e in enumerate(s.eng):
            if restart >> i & 1: e.restart(); e.ir = s.imem[e.pc]
            if flush >> i & 1: e.tx.clear(); e.rx.clear()
            e.en = bool(en >> i & 1)
        s.act[3] = 1; s.act[4] = en | restart << 8 | flush << 16
    def settle(s):
        if s.pend: s.w(6, *s.pend, *s.act, *s.snap()); s.pend = None; s.act = [0]*6
    def clock(s, pads):
        if not s.began:
            s.w(0)
            for i, v in enumerate(s.imem): s.w(1, i, v)
            for i, e in enumerate(s.eng):
                for a, v in enumerate(cfgwords(e.cfg)): s.w(2, 1 << i, a, v)
                for v in e.tx: s.w(4, 1 << i, v)
            s.w(3, s.pin_out & 0x7FFF | s.pin_oe << 16 | s.od_mask << 24)
            en = sum(e.en << i for i, e in enumerate(s.eng)); s.w(5, en | (0 if s.cold else 0x300)); s.began = True
        s.settle()
        s.pend = [pads & 0x1FFF, s.hset, s.hclr]
        super().clock(pads)
def replay(binary=BIN):
    r = subprocess.run([str(binary)], input=bytes(Rec.log), capture_output=True); Rec.log = bytearray()
    return r.returncode, r.stdout.decode().strip()
