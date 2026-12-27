"""Prove lemma_core around the engines: memory, FIFOs, pins, flags. usage: python3 formal/core.py [rtl_dir] [-a: list all failures]"""
import re, sys, pathlib, subprocess, shutil, time, split
from concurrent.futures import ThreadPoolExecutor
R = pathlib.Path(__file__).resolve().parent.parent; ALL = "-a" in sys.argv; args = [a for a in sys.argv[1:] if a[0] != "-"]
RTL = pathlib.Path(args[0]) if args else R/"src"; W = R/"formal/work"/("core_" + RTL.name); shutil.rmtree(W, ignore_errors=True); W.mkdir(parents=True)
text = (R/"formal/core.sv").read_text(); macro = re.search(r"`define QUEUE.*?end\n", text, re.S)[0]
body, names = split.rewrite(text.replace(macro, "")); (W/"split.sv").write_text(macro + body.replace("endmodule", split.driver(len(names)) + "endmodule"))
def path(n):
    if m := re.fullmatch(r"e(\d)_(\w+)", n): return f"\\c.eng[{m[1]}]." + (m[2] if m[2] in ("fa0", "fa1") else "e." + m[2])
    if m := re.fullmatch(r"([tr])(\d)(rp|wp|m\d)", n): return f"\\c.eng[{m[2]}].{m[1]}x." + (m[3] if m[3] != "m" + m[3][1:] else f"mem[{m[3][1]}]")
    if m := re.fullmatch(r"im(\d+)", n): return f"\\c.imem[{m[1]}]"
    return {"c_od": "\\c.od_mask"}.get(n, "\\c." + n[2:])
views = [n for n in re.findall(r"wire \[\d+:0\] u_(\w+),", text)]
def ob(i):
    ys = [f"read_verilog -sv -formal -DOB={i} {W}/split.sv", f"read_verilog -formal {R}/formal/engine_stub.v", f"read_verilog -mem2reg {RTL}/lemma_core.v {RTL}/lemma_fifo.v",
          "hierarchy -check -top core", "proc -norom", "flatten"] + [f"connect -set u_{n} {path(n)}" for n in views] + ["opt -keepdc", "opt_clean", "prep -top core"]
    (W/f"ob{i}.sby").write_text("[options]\nmode prove\ndepth 1\n\n[engines]\nsmtbmc yices\n\n[script]\n" + "\n".join(ys) + "\n")
    t = time.time(); r = subprocess.run(["timeout", "-k", "5", "240", "sby", "-f", f"ob{i}.sby"], cwd=W, capture_output=True, text=True); return i, r.returncode, r.stdout, time.time() - t
t0 = time.time(); bad = []
with ThreadPoolExecutor(2) as ex:
    for i, rc, out, dt in ex.map(ob, range(len(names))):
        if rc or dt > 30 or "-v" in sys.argv: print(f"   {'ok' if rc == 0 else 'FAILS' if 'Assert failed' in out else 'ERROR' if 'ERROR:' in out else 'timeout':8} {dt:4.0f} s  {names[i]}", flush=True)
        if rc:
            bad.append(i)
            if "ERROR:" in out and "Assert failed" not in out: ex.shutdown(wait=False, cancel_futures=True); sys.exit("\n".join(l for l in out.splitlines() if "ERROR" in l)[:600])
            if not ALL: ex.shutdown(wait=False, cancel_futures=True); break
if bad: sys.exit(f"NOT PROVED: {[names[i] for i in bad]}")
print(f"PROVED: whatever the engines do ({len(names)} obligations, {time.time() - t0:.0f} s)")
