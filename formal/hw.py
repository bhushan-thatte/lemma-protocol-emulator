"""Prove the hardware, for every program and every input.
usage: python3 formal/hw.py isa|core|host [rtl_dir] [-a: list every failing obligation] [-v: list all]
  isa   one engine does what the instruction set says            (isa.sv)
  core  memory, FIFOs, pins and flags around the engines         (core.sv, engines replaced by engine_stub.v)
  host  the SPI port: every command, word and cut-off frame      (host.sv)"""
import re, sys, pathlib, subprocess, shutil, time, split
from concurrent.futures import ThreadPoolExecutor
R = pathlib.Path(__file__).resolve().parent.parent; F = R/"formal"
def core_path(n):
    if m := re.fullmatch(r"e(\d)_(\w+)", n): return f"\\c.eng[{m[1]}]." + (m[2] if m[2] in ("fa0", "fa1") else "e." + m[2])
    if m := re.fullmatch(r"([tr])(\d)(rp|wp)", n): return f"\\c.eng[{m[2]}].{m[1]}x.{m[3]}"
    if m := re.fullmatch(r"([tr])(\d)m(\d)", n): return f"\\c.eng[{m[2]}].{m[1]}x.mem[{m[3]}]"
    if m := re.fullmatch(r"im(\d+)", n): return f"\\c.imem[{m[1]}]"
    return {"c_od": "\\c.od_mask"}.get(n, "\\c." + n[2:])
CFG = dict(zip("poly crcin crcout apush apull iright oright uthr pthr jpin ibase sddir sdopt sdcount sdbase scount sbase ocount obase start wtop wbot div".split(),
    "poly crc_in crc_out autopush autopull in_right out_right push_thr pull_thr jmp_pin in_base side_dir side_opt side_count side_base set_count set_base out_count out_base start wrap_top wrap_bot div".split()))
TARGET = {  # RTL files, name of the RTL register behind each view, clocks needed by the cover
    "isa":  (["engine", "arith"], lambda n: "\\e." + n, 14),
    "core": (["core", "fifo"], core_path, 0),
    "host": (["host"], lambda n: "\\h." + n, 200)}
def prove(what, rtl=R/"src", all_=False, verbose=False, stop=lambda s: None):
    """returns (names that failed, number of obligations, seconds)"""
    files, path, cover = TARGET[what]; rtl = pathlib.Path(rtl); W = F/"work"/f"hw_{what}_{rtl.name}"; shutil.rmtree(W, ignore_errors=True); W.mkdir(parents=True)
    text = (F/f"{what}.sv").read_text(); m = re.search(r"`define QUEUE.*?end\n", text, re.S); macro = m[0] if m else ""
    body, names = split.rewrite(re.sub(r"`ifdef COVER.*?`endif", "", text.replace(macro, "") if macro else text, flags=re.S))
    (W/"split.sv").write_text(macro + body.replace("endmodule", split.driver(len(names)) + "endmodule"))
    views = [(f"u_{n}", path(n)) for n in re.findall(r"wire \[\d+:0\] u_(\w+)[,;]", text)] + [(n, f"\\e.{n[2:]}") for n in re.findall(r"wire \[\d+:0\] (c_\w+);", text) if what == "isa"]
    assert len([v for v in views if v[0][:2] == "u_"]) == len(set(re.findall(r"\bu_\w+", re.sub(r"//.*", "", text)))), "a view is not connected"
    def run(tag, mode, depth, spec, cap=240):
        ys = [spec] + ([f"read_verilog -formal {F}/engine_stub.v"] if what == "core" else []) + ["read_verilog -mem2reg " + " ".join(f"{rtl}/lemma_{f}.v" for f in files),
              "setattr -mod -unset keep_hierarchy *", f"hierarchy -check -top {what}", "proc -norom", "flatten"] + [f"connect -set {a} {b}" for a, b in views] + ["opt -keepdc", "opt_clean", f"prep -top {what}"]
        (W/f"{tag}.sby").write_text(f"[options]\nmode {mode}\ndepth {depth}\n\n[engines]\nsmtbmc yices\n\n[script]\n" + "\n".join(ys) + "\n")
        t = time.time(); r = subprocess.run(["timeout", "-k", "5", str(cap), "sby", "-f", f"{tag}.sby"], cwd=W, capture_output=True, text=True); o = r.stdout
        if "ERROR:" in o and "Assert failed" not in o: raise SystemExit("\n".join(l for l in o.splitlines() if "ERROR" in l)[:800])
        return r.returncode, o, time.time() - t
    t0 = time.time(); bad = []
    with ThreadPoolExecutor(2) as ex:
        for i, (rc, o, dt) in enumerate(ex.map(lambda i: run(f"ob{i}", "prove", 1, f"read_verilog -sv -formal -DOB={i} {W}/split.sv"), range(len(names)))):
            if verbose or all_ and rc or dt > 60: print(f"   {'ok' if rc == 0 else 'FAILS' if 'Assert failed' in o else 'timeout':8} {dt:4.0f} s  {names[i]}", flush=True)
            if rc:
                bad.append(names[i])
                if not all_: ex.shutdown(wait=False, cancel_futures=True); break
    if not bad and cover and rtl == R/"src":
        rc, _, dt = run("cover", "cover", cover, f"read_verilog -sv -formal -DCOVER {F}/{what}.sv", 500); print(f"   cover: {'reached' if rc == 0 else 'FAILED'} ({dt:.0f} s)"); bad += ["cover"] if rc else []
    return bad, len(names), time.time() - t0
if __name__ == "__main__":
    a = [x for x in sys.argv[1:] if x[0] != "-"]
    if not a or a[0] not in TARGET: sys.exit(__doc__)
    bad, n, dt = prove(a[0], *a[1:2], all_="-a" in sys.argv, verbose="-v" in sys.argv)
    print(f"NOT PROVED: {bad}" if bad else f"PROVED: {a[0]}, every input, no limit on time ({n} obligations, {dt:.0f} s)"); sys.exit(bool(bad))
