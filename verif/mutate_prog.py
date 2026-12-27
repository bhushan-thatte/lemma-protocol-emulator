"""Plants one bug at a time in every line of the I2S and display programs: a longer delay, a flipped side pin, another count
or constant, a missing line. Run: python verif/mutate_prog.py"""
import pathlib, re, shutil, subprocess, sys, tempfile
R = pathlib.Path(__file__).resolve().parent.parent
def harmless(prog, l, n):
    """Changes that keep every signal inside the device's limits: a slower display clock, or a narrower BCLK high pulse."""
    if n is None: return False
    if prog == "oled": return n == l + " [1]"
    return bool(re.match(r"  jmp x-- (left|right)", l)) and n in (l.replace("side 1", "side 0"), l.replace("side 3", "side 2"))
tot = missed = skipped = 0
for prog, test in (("i2s", "test_i2s_duplex"), ("oled", "test_oled")):
    src = (R/f"prog/{prog}.lem").read_text().split("\n"); d = pathlib.Path(tempfile.mkdtemp())
    shutil.copytree(R, d/"r", ignore=shutil.ignore_patterns(".git", "obj", "__pycache__", "work"))
    for i, l in enumerate(src):
        if not l.startswith("  "): continue
        m = re.search(r"\[(\d)\]", l); new = [l.replace(m[0], f"[{int(m[1]) + 1}]") if m else l + " [1]"]
        m = re.search(r"side (\d)", l); new += [l.replace(m[0], f"side {int(m[1]) ^ b}") for b in ((1, 2) if prog == "i2s" else (1,))]
        m = re.match(r"  (set|out|in) (\w+) (\d+)", l)
        if m: k = int(m[3]); new.append(l.replace(m[0], f"  {m[1]} {m[2]} {k ^ 1 if m[1] == 'set' else k + 1 if k < 31 else 30}"))
        for n in new + [None]:
            if harmless(prog, l, n): skipped += 1; continue
            (d/f"r/prog/{prog}.lem").write_text("\n".join(src[:i] + [n or ""] + src[i+1:])); tot += 1
            if not subprocess.run([sys.executable, "-m", "pytest", "-q", "-x", "-k", test, str(d/"r/verif/test_unplanned.py")], capture_output=True).returncode:
                missed += 1; print("MISSED", prog, l.strip(), "->", n and n.strip())
    shutil.rmtree(d)
print(f"caught {tot - missed} of {tot}; {skipped} harmless changes left out")
