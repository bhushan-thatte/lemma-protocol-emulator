"""Prove that the engine follows the instruction set for every program. usage: python3 formal/isa.py [rtl_dir] [-a: list all failures]"""
import sys, pathlib, subprocess, shutil, time, split
from concurrent.futures import ThreadPoolExecutor
R = pathlib.Path(__file__).resolve().parent.parent; ALL = "-a" in sys.argv; args = [a for a in sys.argv[1:] if a[0] != "-"]
RTL = pathlib.Path(args[0]) if args else R/"src"; W = R/"formal/work"/("isa_" + RTL.name); shutil.rmtree(W, ignore_errors=True); W.mkdir(parents=True)
body, names = split.rewrite((R/"formal/isa.sv").read_text()); (W/"split.sv").write_text(body.replace("endmodule", split.driver(len(names)) + "endmodule"))
view = "pc seq tgt icnt ocnt ir bub dz irqwait wake delay x y isr osr crc timer divc fval fbase fcnt".split()
cfg = "poly crc_in crc_out autopush autopull in_right out_right push_thr pull_thr jmp_pin in_base side_dir side_opt side_count side_base set_count set_base out_count out_base start wrap_top wrap_bot div".split()
def ob(i, mode="prove", depth=1):
    ys = [f"read_verilog -sv -formal -DOB={i} {W}/split.sv" if mode == "prove" else f"read_verilog -sv -formal -DCOVER {R}/formal/isa.sv", "read_verilog " + " ".join(f"{RTL}/lemma_{m}.v" for m in ("engine", "arith")), "setattr -mod -unset keep_hierarchy *",
          "hierarchy -check -top isa", "proc -norom", "flatten"] + [f"connect -set u_{v} \\e.{v}" for v in view] + [f"connect -set c_{c} \\e.{c}" for c in cfg] + ["opt -keepdc", "opt_clean", "prep -top isa"]
    (W/f"ob{i}.sby").write_text(f"[options]\nmode {mode}\ndepth {depth}\n\n[engines]\nsmtbmc yices\n\n[script]\n" + "\n".join(ys) + "\n")
    t = time.time(); r = subprocess.run(["timeout", "-k", "5", "240", "sby", "-f", f"ob{i}.sby"], cwd=W, capture_output=True, text=True)
    return i, r.returncode, r.stdout, time.time() - t
t0 = time.time(); bad = []
with ThreadPoolExecutor(2) as ex:
    for i, rc, out, dt in ex.map(ob, range(len(names))):
        if rc or dt > 30 or "-v" in sys.argv: print(f"   {'ok' if rc == 0 else 'FAILS' if 'Assert failed' in out else 'ERROR' if 'ERROR:' in out else 'timeout':8} {dt:4.0f} s  {names[i]}", flush=True)
        if rc:
            bad.append(i)
            if "ERROR:" in out and "Assert failed" not in out: sys.exit("\n".join(l for l in out.splitlines() if "ERROR" in l)[:600])
            if not ALL: ex.shutdown(wait=False, cancel_futures=True); break
if bad: sys.exit(f"NOT PROVED: {[names[i] for i in bad]}")
print(f"PROVED: every program, every input ({len(names)} obligations, {time.time() - t0:.0f} s)")
_, rc, _, dt = ob("cover", "cover", 14); print(f"cover: {'reached' if rc == 0 else 'FAILED'} ({dt:.0f} s)"); sys.exit(rc)
