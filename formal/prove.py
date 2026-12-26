"""Prove a compiled program against its pin-level specification on the unmodified RTL.
usage: python3 formal/prove.py uart_tx [firmware.lem [rtl_dir]] [-a: list every failing obligation] [-c: cover only] [-r: only look for a real failure]"""
import sys, re, copy, pathlib, subprocess, time, shutil
ALL, COVER, HUNT = (f in sys.argv for f in ("-a", "-c", "-r")); sys.argv = [a for a in sys.argv if a not in ("-a", "-c", "-r")]
R = pathlib.Path(__file__).resolve().parent.parent; sys.path[:0] = [str(R/"tools")]
from asm import assemble; from sim import Chip
name = sys.argv[1]; src = pathlib.Path(sys.argv[2]) if len(sys.argv) > 2 else R/"prog"/f"{name}.lem"
W = R/"formal/work"/(name + "_" + src.stem); shutil.rmtree(W, ignore_errors=True); W.mkdir(parents=True)
words, cfg, chip, _ = assemble(src.read_text())

# ---- harvest: walk every reachable combination of engine control state, FIFO level and spec position on
# the golden model, letting the host push or not push at every step. Data does not steer this program.
(W/"prog.vh").write_text("".join(f"  localparam [19:0] e_ir{i} = 20'd{w};\n" for i, w in enumerate(words)))
spec = (R/"formal"/f"{name}.sv").read_text(); opt = lambda k, d: int((re.search(rf"prove: {k}=(\d+)", spec) or [0, d])[1])
depth, idle, qbits = opt("cover-depth", 0), opt("idle-pads", 0), opt("q-bits", 8)
if 'include "rel.vh"' in spec:
    rel = {}
    c = Chip([cfg]); c.imem[:len(words)] = words; c.eng[0].en = True
    for k, v in chip.items(): setattr(c, k, v)
    todo, seen = [(c, False, 0)], set()
    while todo:
        c, busy, t = todo.pop(); e = c.eng[0]; pin = c.pad_out() & 1
        key = (e.pc, e.delay, e.x, e.ocnt, len(e.tx), busy, t, pin)
        if key in seen: continue
        seen.add(key); start = not busy and not pin; t = 0 if start else t
        rel.setdefault(key[:4], set()).add(t if busy or start else 80)
        if busy or start: busy = t != 79; t = t + 1 if busy else 0
        for push in (0, 1):
            d = copy.deepcopy(c); d.clock(0)
            if push and d.can_push(0): d.push(0, 0)
            todo.append((d, busy, t))
    v = ["reg rel; always @* begin rel = 0; case ({e_pc, e_delay, e_x, e_ocnt})"]
    for (pc, d, x, o), s in sorted(rel.items()):
        ok = " || ".join(f"mon=={m}" for m in sorted(s))
        v.append(f"  {{6'd{pc},5'd{d},32'd{x},6'd{o}}}: rel = e_ir=={c.imem[pc]} && ({ok});")
    (W/"rel.vh").write_text("\n".join(v) + "\n  default: ; endcase end\n")
    print(f"explored {len(seen)} model states: {len(rel)} control states, {sum(map(len, rel.values()))} state pairs")

# ---- the loaded chip: registers start at the state the host leaves behind
E = "core.eng[0].e."
init = {E+f: (getattr(cfg, f), n) for f, n in dict(wrap_bot=6, wrap_top=6, start=6, out_base=4, out_count=4, set_base=4, set_count=3, side_base=4,
    side_count=3, side_opt=1, side_dir=1, in_base=4, jmp_pin=4, out_right=1, in_right=1, autopull=1, autopush=1, crc_out=1, crc_in=1).items()}
init |= {E+"pull_thr": (cfg.pull_thr & 31, 5), E+"push_thr": (cfg.push_thr & 31, 5), E+"poly": (cfg.crc_poly, 32), E+"pc": (cfg.start, 6), E+"seq": (cfg.wrap_bot if cfg.start == cfg.wrap_top else (cfg.start + 1) % 64, 6), E+"ir": (words[cfg.start], 20),
    "core.pin_out": (chip.get("pin_out", 0), 15), "core.pin_oe": (chip.get("pin_oe", 0), 8), "core.od_mask": (chip.get("od_mask", 0), 8), "core.en": (1, 1), "core.irq": (0, 8)}
init[E+"dz"] = (1, 1); init[E+"wake"] = (0, 2); init[E+"tgt"] = (words[cfg.start] & 63, 6)
init |= {E+f: (0, n) for f, n in dict(bub=1, x=32, y=32, isr=32, osr=32, crc=32, timer=32, icnt=6, delay=5, irqwait=1, divc=16, stalled=1).items()} | {E+"ocnt": (32, 6)}
for f in ("tx", "rx"): init |= {f"core.eng[0].{f}.{r}": (0, n) for r, n in dict(rp=2, wp=2, count=3).items()}
init |= {"core.sync0": (idle, 13), "core.sync1": (idle, 13)}      # the host loads for thousands of clocks, so the idle level has settled
for i in range(64): init[f"core.imem[{i}]"] = (words[i] if i < len(words) else 0, 20)
conn = dict(e_pc="pc", e_seq="seq", e_wt="wrap_top", e_wb="wrap_bot", e_delay="delay", e_x="x", e_osr="osr", e_ocnt="ocnt", e_divc="divc", e_ir="ir", e_bub="bub", e_div="div", e_icnt="icnt", e_isr="isr", e_y="y", e_dz="dz", e_tgt="tgt", e_wake="wake")
ys = [f"read_verilog -sv -formal -I{W} -I{R}/formal {R}/formal/{name}.sv", f"read_verilog {R}/src/lemma_core.v {R}/src/lemma_engine.v {R}/src/lemma_fifo.v {R}/src/lemma_arith.v", "setattr -mod -unset keep_hierarchy *",
      "hierarchy -check -top proof", "proc -norom", "flatten", "select -assert-count 1 w:core.imem[63]"]
ys += [f"connect -set {a} \\{E}{b}" for a, b in conn.items()] + ["connect -set e_en \\core.en", "connect -set e_sync0 \\core.sync0", "connect -set e_sync1 \\core.sync1", "connect -set e_out \\core.pin_out", "connect -set e_oe \\core.pin_oe",
      *(f"connect -set {f}_{r} \\core.eng[0].{f}.{r}" for f in ("tx", "rx") for r in ("rp", "wp")),
      *(f"connect -set {f}_m{i} \\core.eng[0].{f}.mem[{i}]" for f in ("tx", "rx") for i in range(4))]
for n, (val, wid) in init.items(): ys += [f"select -assert-count 1 w:{n}", f"setattr -set init {wid}'b{val:0{wid}b} w:{n}"]
ys += ["opt -keepdc", "opt_clean"]
RTL = pathlib.Path(sys.argv[3]) if len(sys.argv) > 3 else R/"src"
ys = [l.replace(f"{R}/src", str(RTL)) for l in ys]
fast = [f"setattr -set init 16'd1 w:{E}div"] + [f"setattr -set init 32'd0 w:core.eng[0].tx.mem[{i}]" for i in range(4)] + [f"setattr -set init {qbits}'d0 w:q[*", f"setattr -set init 13'd{idle} w:core.sync0 w:core.sync1", "opt -keepdc"]
def run(tag, mode, depth, ys_=None, cap=150):
    y = ys_ or ys
    (W/f"{tag}.sby").write_text(f"[options]\nmode {mode}\ndepth {depth}\n\n[engines]\nsmtbmc yices\n\n[script]\n" + "\n".join(y) + "\nprep -top proof\n")
    t0 = time.time(); r = subprocess.run(["timeout", "-k", "5", str(cap), "sby", "-f", f"{tag}.sby"], cwd=W, capture_output=True, text=True)
    return r.returncode, r.stdout, time.time() - t0
# ---- small specs go to the solver whole; `prove: split` gives it one obligation per assertion (see split.py)
if COVER or HUNT: rc, how, dt = int(HUNT), "", 0
elif "prove: split" not in spec:
    rc, out, dt = run("prove", "prove", 2); how = ""
else:
    import split; from concurrent.futures import ThreadPoolExecutor
    glue, n0 = split.rewrite(re.sub(r"`ifdef FAST.*?`else(.*?)`endif", r"\1", (R/"formal/glue.vh").read_text(), flags=re.S))
    body, n1 = split.rewrite(re.sub(r"`ifdef FAST.*?`endif", "", spec, flags=re.S), len(n0)); names = n0 + n1
    (W/"glue_s.vh").write_text(glue); (W/"split.sv").write_text(body.replace("glue.vh", "glue_s.vh").replace("endmodule", split.driver(len(names)) + "endmodule"))
    base = list(ys)
    def ob(i):
        global ys
        y = [base[0].replace(f"{R}/formal/{name}.sv", f"{W}/split.sv").replace("read_verilog", f"read_verilog -DOB={i}", 1)] + base[1:]
        return (i, *run(f"ob{i}", "prove", 1, ys_=y))
    t0 = time.time(); bad = []
    with ThreadPoolExecutor(2) as ex:
        for i, r, o, d in ex.map(ob, range(len(names))):
            if r or d > 20 or "-v" in sys.argv: print(f"   {'ok     ' if r == 0 else 'FAILS  ' if 'Assert failed' in o else 'ERROR  ' if 'ERROR:' in o else 'timeout'} {d:4.0f} s  {i}: {names[i]}", flush=True)
            if r: bad.append(i)
            if r and not ALL: ex.shutdown(wait=False, cancel_futures=True); break
    rc, dt = int(bool(bad)), time.time() - t0
    how = f"{len(names)} obligations, "
if rc == 0:
    if not COVER: print(f"PROVED: {how}for all data, host timing and dividers, no cycle limit ({dt:.0f} s)")
    ys[0] = ys[0].replace("read_verilog", "read_verilog -DFAST"); ys[-2:-2] = fast; rc, out, dt = run("cover", "cover", depth, cap=500)
    n = len([l for l in out.splitlines() if "reached cover" in l.lower() and "summary" not in l]); print(f"cover: {'reached' if rc == 0 else 'TIMEOUT' if rc == 124 else 'FAILED'} ({dt:.0f} s)"); sys.exit(rc)
if ALL: sys.exit(1)
print("not proved; looking for a real failure from the loaded state")
ys[0] = ys[0].replace("read_verilog", "read_verilog -DFAST -DSPEC_ONLY"); ys[-2:-2] = fast; rc, out, dt = run("refute", "bmc", 2 * depth, cap=500)
bad = sorted({l.split("proof.")[1].split(" at ")[0] for l in out.splitlines() if "summary" in l and "failed assertion" in l})
step = [l.split("step ")[1].split(".")[0] for l in out.splitlines() if "Checking assertions in step" in l][-1:]
print(f"REFUTED: {bad} at clock {step[0]} ({dt:.0f} s)" if bad else f"no failure within {2 * depth} clocks ({dt:.0f} s)"); sys.exit(1)
