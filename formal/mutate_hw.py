"""Plant one bug at a time and require the hardware proofs to reject it. usage: python3 formal/mutate_hw.py [isa|core|host]
Uses the bug lists of verif/mutate_rtl.py and verif/mutate_host.py. isa takes about 45 minutes, core and host a few each."""
import re, sys, pathlib, shutil, tempfile, hw
R = hw.R; E, C, F, A, H, T = (f"lemma_{x}.v" for x in ("engine", "core", "fifo", "arith", "host", "top"))
def bugs(f): return eval(re.search(r"^M = \[.*?\]\s*$", (R/"verif"/f).read_text(), re.S | re.M)[0][4:])
rtl, host = bugs("mutate_rtl.py"), bugs("mutate_host.py")
M = {"isa": [m for m in rtl if m[0] in (E, A)], "host": [m for m in host if m[0] == H] + [
        (H, "sck_s[1] & ~sck_s[2] & ~cs_s[1]", "sck_s[1] & ~sck_s[2] & ~cs_s[0]"), (H, "mosi_s <= {mosi_s[0], mosi}", "mosi_s <= {mosi, mosi}")],
     "core": [m for m in rtl if m[0] in (C, F)] + [(C, "pin_oe & ~(od_mask & pin_out[7:0])", "pin_oe"), (C, "i < N; i = i + 1", "i < 1; i = i + 1"), (C, "cfg_data[8 + g]", "cfg_data[8]"),
        (C, "cfg_data[16 + g]", "cfg_data[8 + g]"), (C, "imem[fa1]", "imem[fa0]"), (C, "if (pin_we)", "if (pin_we & ~ctrl_we)"), (F, "else if (flush)", "else if (flush & ~push)")]}
if __name__ == "__main__":
    total = missed = 0
    for what in sys.argv[1:] or ["core", "host", "isa"]:
        for f, a, b in M[what]:
            d = pathlib.Path(tempfile.mkdtemp())/"rtl"; shutil.copytree(R/"src", d); s = (d/f).read_text(); assert a in s, a; (d/f).write_text(s.replace(a, b, 1))
            bad, _, dt = hw.prove(what, d); shutil.rmtree(d.parent); total += 1; missed += not bad
            print(f"{'rejected' if bad else 'SURVIVED'} {what} {dt:4.0f} s  {a[:44]!r} -> {b[:34]!r}  {bad}", flush=True)
    print(f"rejected {total - missed}/{total}"); sys.exit(bool(missed))
