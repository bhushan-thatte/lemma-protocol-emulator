"""Plants one bug at a time in every line of the later programs: a longer delay, a flipped side pin, another count, constant,
level or branch, a missing line. Run: python verif/mutate_prog.py [program ...]"""
import pathlib, re, shutil, subprocess, sys, tempfile
R = pathlib.Path(__file__).resolve().parent.parent
def harmless(prog, l, n):
    """Changes that keep every signal inside the device's limits: a slower display clock, or a narrower BCLK high pulse."""
    if prog == "i2c_target": return n is not None and (n, l.strip()) == ("  in pins 2", "in pins 1") or n is None and l.strip() == "mov isr !null"  # same answer in the documented bits
    if n is None: return False
    if prog == "jtag": return n == "  push side 1"                       # a longer high pulse
    if prog == "oled": return n == l + " [1]"
    return bool(re.match(r"  jmp x-- (left|right)", l)) and n in (l.replace("side 1", "side 0"), l.replace("side 3", "side 2"))
PROGS = {"i2s": ("test_unplanned", "test_i2s_duplex"), "oled": ("test_unplanned", "test_oled"), "jtag": ("test_targets", "test_jtag"),
         "spi_mode1": ("test_targets", "test_spi_modes"), "spi_mode2": ("test_targets", "test_spi_modes"), "spi_mode3": ("test_targets", "test_spi_modes"),
         "spi_target": ("test_targets", "test_spi_target"), "i2c_target": ("test_targets", "test_i2c_target"),
         "can_rx": ("test_can", "test_"), "can_tx": ("test_can", "test_")}
def variants(prog, l):
    l = l.split(";")[0].rstrip(); d = re.search(r"\[(\d+)\]", l); side = re.search(r"side (\d)", l); new = []
    new.append(l.replace(d[0], f"[{int(d[1]) + 1}]") if d and int(d[1]) < 7 else l.replace(d[0], "[1]") if d else l + " [1]")
    if side: new += [l.replace(side[0], f"side {int(side[1]) ^ b}") for b in ((1, 2) if prog == "i2s" else (1,))]
    m = re.match(r"  (set|out|in) (\w+) (\d+)", l)
    if m: k = int(m[3]); new.append(l.replace(m[0], f"  {m[1]} {m[2]} {k ^ 1 if m[1] == 'set' else k + 1 if k < 31 else 30}"))
    m = re.match(r"  wait (\d)", l)
    if m: new.append(l.replace(m[0], f"  wait {1 - int(m[1])}"))
    m = re.match(r"  jmp (pin|osrb|!y|x--) (\w+)", l)
    if m: new.append(l.replace(m[0], f"  jmp {m[2]}"))
    return l, new + [None]
tot = missed = skipped = slower = 0
for prog in sys.argv[1:] or PROGS:
    file, test = PROGS[prog]
    src = (R/f"prog/{prog}.lem").read_text().split("\n"); d = pathlib.Path(tempfile.mkdtemp()); t0 = tot; m0 = missed
    shutil.copytree(R, d/"r", ignore=shutil.ignore_patterns(".git", "obj", "__pycache__", "work"))
    for i, line in enumerate(src):
        if not line.startswith("  "): continue
        l, new = variants(prog, line)
        for n in new:
            if harmless(prog, l, n): skipped += 1; continue
            (d/f"r/prog/{prog}.lem").write_text("\n".join(src[:i] + [n or ""] + src[i+1:])); tot += 1
            key = f"{test} and {prog[-1]}-" if prog.startswith("spi_mode") else test
            try: rc = subprocess.run([sys.executable, "-m", "pytest", "-q", "-x", "-k", key, str(d/f"r/verif/{file}.py")], capture_output=True, timeout=120).returncode
            except subprocess.TimeoutExpired: rc = 1
            if not rc and n and re.sub(r" ?\[\d+\]", "", n) == re.sub(r" ?\[\d+\]", "", l) and not l.endswith("[7]"): slower += 1; tot -= 1; continue
            if not rc: missed += 1; print("MISSED", prog, i + 1, l.strip(), "->", n and n.strip(), flush=True)
    shutil.rmtree(d); print(f"{prog}: caught {tot - t0 - missed + m0} of {tot - t0}", flush=True)
print(f"caught {tot - missed} of {tot}; {skipped} harmless changes left out; {slower} more only added a clock or a tick and still met the rated speed")
