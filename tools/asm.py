"""Lemma assembler / disassembler. Errors carry the source line. `.cfg key value` keeps
engine configuration next to the code, so a .lem file fully describes a protocol."""
import re, sys
from dataclasses import fields
from isa import *
from sim import Cfg

class AsmError(Exception): pass
KEYS = {f.name for f in fields(Cfg)}
CHIP = {"od_mask", "pin_out", "pin_oe"}

def assemble(text, origin=0, defines=None):
    cfg, chip, labels, defs, lines = {}, {}, {}, dict(defines or {}), []
    wb = wt = None
    def num(t, ln, lo=0, hi=M32):
        try: v = eval(t, {"__builtins__": {}}, {**defs, **labels})
        except Exception: raise AsmError(f"line {ln}: bad value '{t}'")
        if not isinstance(v, int) or not lo <= v <= hi: raise AsmError(f"line {ln}: {t}={v} outside {lo}..{hi}")
        return v
    for ln, raw in enumerate(text.splitlines(), 1):
        l = raw.split(";")[0].strip()
        if not l: continue
        p = l.split()
        if p[0] == ".wrap_target": wb = origin + len(lines)
        elif p[0] == ".wrap": wt = origin + len(lines) - 1
        elif p[0] == ".define": defs.setdefault(p[1], num(" ".join(p[2:]), ln))
        elif p[0] == ".cfg":
            if p[1] not in KEYS | CHIP: raise AsmError(f"line {ln}: unknown config '{p[1]}'")
            (chip if p[1] in CHIP else cfg)[p[1]] = num(" ".join(p[2:]), ln)
        elif p[0] == ".side_set":
            cfg["side_count"] = num(p[1], ln, 0, 5); cfg["side_opt"] = int("opt" in p); cfg["side_dir"] = int("pindirs" in p)
            if cfg["side_count"] + cfg["side_opt"] > 5: raise AsmError(f"line {ln}: side-set uses more than 5 bits")
        elif p[0][0] == ".": raise AsmError(f"line {ln}: unknown directive {p[0]}")
        elif l.endswith(":"):
            if l[:-1] in labels: raise AsmError(f"line {ln}: duplicate label {l[:-1]}")
            labels[l[:-1]] = origin + len(lines)
        else: lines.append((ln, l))
    if origin + len(lines) > IMEM: raise AsmError(f"program needs {len(lines)} words, does not fit")
    sc, so = cfg.get("side_count", 0), cfg.get("side_opt", 0)
    dbits = 5 - sc - so
    words = []
    for ln, l in lines:
        dly = 0; sv = None
        m = re.search(r"\[([^\]]+)\]\s*$", l)
        if m: dly = num(m[1], ln, 0, (1 << dbits) - 1); l = l[:m.start()].strip()
        m = re.search(r"\bside\s+(\S+)$", l)
        if m:
            if not sc: raise AsmError(f"line {ln}: side without .side_set")
            sv = num(m[1], ln, 0, (1 << sc) - 1); l = l[:m.start()].strip()
        if sc and not so and sv is None: raise AsmError(f"line {ln}: side value required")
        sd = dly | ((sv or 0) << dbits) | ((1 << 4) if so and sv is not None else 0)
        t = l.replace(",", " ").split(); op, r = t[0], t[1:]
        def loc(n, ok):
            if n not in LOC or LOC.index(n) not in ok: raise AsmError(f"line {ln}: '{n}' not allowed here")
            return LOC.index(n)
        try:
            if op == "jmp":
                c = COND.index(r[0]) if len(r) == 2 else 0
                w = JMP << 17 | c << 6 | num(r[-1], ln, 0, IMEM - 1)
            elif op == "wait":
                if r[0] == "timer": w = WAIT << 17 | (r[1:] == ["reload"]) << 11 | 3 << 9
                else: w = WAIT << 17 | num(r[0], ln, 0, 1) << 11 | WSRC.index(r[1]) << 9 | num(r[2], ln, 0, 7 if r[1] == "irq" else 15)
            elif op in ("in", "out"):
                n = num(r[1], ln, 1, 32)
                if op == "out" and r[0] == "crc" and n != 1: raise AsmError(f"line {ln}: crc takes 1 bit per instruction")
                w = (IN if op == "in" else OUT) << 17 | loc(r[0], SRC_OK if op == "in" else DST_OUT) << 5 | n & 31
            elif op in ("push", "pull"):
                iff = "iffull" if op == "push" else "ifempty"
                if set(r) - {iff, "block", "noblock"}: raise AsmError(f"line {ln}: bad operand")
                w = PUSHPULL << 17 | (op == "pull") << 11 | (iff in r) << 10 | ("noblock" not in r) << 9
            elif op == "mov":
                o = 1 if r[1][0] in "!~" else 2 if r[1][:2] == "::" else 0
                w = MOV << 17 | loc(r[0], DST_MOV) << 8 | o << 4 | loc(r[1].lstrip("!~:"), SRC_OK)
            elif op == "irq": w = IRQ << 17 | IRQM.index(r[0]) << 10 | num(r[1], ln, 0, 7)
            elif op == "set": w = SET << 17 | loc(r[0], DST_SET) << 5 | num(r[1], ln, 0, 31)
            elif op == "nop": w = MOV << 17 | 2 << 8 | 2
            else: raise AsmError(f"line {ln}: unknown instruction '{op}'")
        except (ValueError, IndexError): raise AsmError(f"line {ln}: cannot parse '{l}'")
        w |= sd << 12
        assert legal(w), (ln, l)
        words.append(w)
    cfg["wrap_bot"] = origin if wb is None else wb
    cfg["wrap_top"] = origin + len(words) - 1 if wt is None else wt
    cfg["start"] = origin
    return words, Cfg(**cfg), chip, labels

def disasm(w, sc=0, so=0):
    if not legal(w): return f".word {w:#07x}"
    op, sd, a = w >> 17, w >> 12 & 31, w & 0xFFF
    n = a & 31 or 32; L = lambda k: LOC[k]
    if op == JMP: t = f"jmp {COND[a >> 6] + ' ' if a >> 6 else ''}{a & 63}"
    elif op == WAIT:
        k = a >> 9 & 3
        t = ("wait timer" + (" reload" if a >> 11 else "")) if k == 3 else f"wait {a >> 11} {WSRC[k]} {a & 31}"
    elif op in (IN, OUT): t = f"{'in' if op == IN else 'out'} {L(a >> 5)} {n}"
    elif op == PUSHPULL:
        p = a >> 11
        t = ("pull" if p else "push") + ((" ifempty" if p else " iffull") if a >> 10 & 1 else "") + (" block" if a >> 9 & 1 else " noblock")
    elif op == MOV: t = f"mov {L(a >> 8)} {MOVOP[a >> 4 & 3]}{L(a & 15)}"
    elif op == IRQ: t = f"irq {IRQM[a >> 10]} {a & 7}"
    else: t = f"set {L(a >> 5)} {a & 31}"
    db = 5 - sc - so
    if sc and (not so or sd >> 4): t += f" side {sd >> db & ((1 << sc) - 1)}"
    if sd & ((1 << db) - 1): t += f" [{sd & ((1 << db) - 1)}]"
    return t
