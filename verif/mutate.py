"""Plant one bug at a time in the golden model; every one must be caught by the test suite."""
import subprocess, pathlib, sys, shutil, tempfile
R = pathlib.Path(__file__).parent.parent; src = (R/"tools/sim.py").read_text()
M = [("e.x != 0, e.y == 0","e.x != 1, e.y == 0"),("e.timer - e.y + 1","e.timer - e.y"),("e.osr >> (32 - n)","e.osr >> (31 - n)"),
("min(32, e.icnt + n)","e.icnt + n + 1"),("e.pc == c.wrap_top","e.pc > c.wrap_top"),("(s.irq & ~s.irqc & ~s.hclr) | s.irqs","(s.irq | s.irqs) & ~s.irqc & ~s.hclr"),
("if k == 2 and pol and not stall","if k == 2 and pol and stall"),("else: e.osr = e.x;","else: e.osr = e.y;"),
("elif irq >> i & 1: stall = True","elif irq >> i & 1: stall = False"),("if full and len(e.rx) >= FIFO_DEPTH","if full and len(e.rx) > FIFO_DEPTH"),
("e.bub = comp","e.bub = False"),("e.ocnt < c.pull_thr, nb","e.ocnt < 32, nb"),("e.icnt + n >= c.push_thr","e.icnt + n > c.push_thr"),("if iff and e.ocnt < c.pull_thr","if iff and e.ocnt <= c.pull_thr"),
("if iff and e.icnt < c.push_thr","if iff and e.icnt <= c.push_thr"),("stall = e.timer < e.y","stall = e.timer <= e.y"),("(not c.side_opt or sd >> 4)","(c.side_opt or sd >> 4)"),
("(e.crc ^ b) & 1","e.crc & 1"),("if n == 1 and c.crc_in: ","if c.crc_in: "),("e.divc = max(e.cfg.div, 1) - 1","e.divc = e.cfg.div"),
("s.pin_oe & ~(s.od_mask & s.pin_out)","s.pin_oe"),("s.sync = [pads & 0x1FFF, s.sync[0]]","s.sync = [pads & 0x1FFF, pads]"),
("elif k == 4: e.isr = d; e.icnt = n","elif k == 4: e.isr = d"),("elif k == 5: e.osr = v; e.ocnt = 0","elif k == 5: e.osr = v"),("elif k == 4: e.isr = v; e.icnt = 0","elif k == 4: e.isr = v"),
("nb = (e.osr if c.out_right","nb = (e.osr if not c.out_right"),("elif k == 6: timer1 = v","elif k == 6: timer1 = v + 1")]
bad = 0; tot = 0
for a, b in M:
    assert a in src, a
    d = pathlib.Path(tempfile.mkdtemp()); shutil.copytree(R, d/"r", ignore=shutil.ignore_patterns(".git", "__pycache__", ".pytest_cache")); (d/"r/tools/sim.py").write_text(src.replace(a, b, 1))
    rc = subprocess.run([sys.executable, "-m", "pytest", "-q", "-x", str(d/"r/verif")], capture_output=True, timeout=300).returncode; shutil.rmtree(d)
    tot += 1; bad += rc == 0
    if rc == 0: print("SURVIVED", a, "->", b)
print(f"killed {tot-bad}/{tot}")
