"""Lemma ISA: the single source of truth for encodings. 20-bit words:
[19:17] opcode | [16:12] side-set/delay | [11:0] operand. Unlisted operand bits must be 0."""
JMP, WAIT, IN, OUT, PUSHPULL, MOV, IRQ, SET = range(8)
COND = ["always", "!x", "x--", "!y", "y--", "x!=y", "pin", "!osre", "osrb", "txne"]
LOC = ["pins", "x", "y", "null", "isr", "osr", "timer", "crc", "pindirs", "pc"]
SRC_OK = set(range(8))                 # pins..crc
DST_OUT = set(range(5)) | {7, 8, 9}    # out: not osr, not timer
DST_MOV = set(range(10))
DST_SET = {0, 1, 2, 8}
WSRC = ["pin", "gpio", "irq", "timer"]
MOVOP = ["", "!", "::"]
IRQM = ["set", "clear", "wait"]
IMEM = 64
M32 = 0xFFFFFFFF

def legal(w):
    """True when the word is a defined instruction (everything else is reserved)."""
    op, a = w >> 17, w & 0xFFF
    if op == JMP:  return (a >> 6) < len(COND)
    if op == WAIT:
        s = (a >> 9) & 3
        if a & 0x1E0: return False
        return [(a & 31) < 16, (a & 31) < 16, (a & 31) < 8, (a & 31) == 0][s]
    if op in (IN, OUT):
        if a >> 9: return False
        loc = (a >> 5) & 15
        if op == IN: return loc in SRC_OK
        return loc in DST_OUT and (loc != 7 or (a & 31) == 1)
    if op == PUSHPULL: return (a & 0x1FF) == 0
    if op == MOV:
        return (a >> 8) in DST_MOV and not a & 0xC0 and ((a >> 4) & 3) < 3 and (a & 15) in SRC_OK
    if op == IRQ:  return (a >> 10) < 3 and not a & 0x3F8
    return not a >> 9 and ((a >> 5) & 15) in DST_SET
