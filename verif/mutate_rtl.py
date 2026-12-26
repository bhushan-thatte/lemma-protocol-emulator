"""Plant one bug at a time in the RTL; random lockstep alone must catch every one."""
import pathlib, shutil, tempfile, sys
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import rtl, test_rtl
S = rtl.R/"src"; E, C, F, A = "lemma_engine.v", "lemma_core.v", "lemma_fifo.v", "lemma_arith.v"
M = [(A,"{c[30:0], 1'b1}","{c[30:0], 1'b0}"),(A,"~(c[31] | k04)","~k04"),(A,"k12 = k11 ? g1[1] : g0[1]","k12 = g0[1]"),(A,"lo | a[4], lo,","a[4], lo,"),(E,"div[15:1] == 15'd0","div == 16'd0"),(E,"divc == 16'd1;","divc == 16'd2;"),(E,"reload ? timer_re","early ? timer_re"),(E,"& ~early & go","& ~early"),(E,"fetch_a0 == wrap_top ?","fetch_a0 > wrap_top ?"),(E,"fetch_a1 == wrap_top ?","fetch_a1 > wrap_top ?"),(E,"seq <= taken ? seq_a1 : seq_a0;","seq <= seq_a0;"),(E,"tgt <= fetch_d1[5:0]; seq <= seq_a1; bub","tgt <= fetch_d1[5:0]; bub"),(E,"ir <= fetch_d1; tgt <= fetch_d1[5:0];","ir <= fetch_d1;"),(E,"ir <= fetch_d1; seq <= seq_a1; end","ir <= fetch_d1; end"),(E,"(wake[1]) begin ir <= fetch_d1;","(wake[1]) begin"),
(E,"tgt <= bub ? pc : ir[5:0];","tgt <= ir[5:0];"),(E,"tgt <= bub ? pc : ir[5:0];","tgt <= pc;"),(E,"dz <= divc == 16'd0;","dz <= 1;"),(E,"tgt <= pc; wake <= 2'd2; dz <= 0;","tgt <= pc; dz <= 0;"),(E,"tgt <= pc; wake <= 2'd2; dz <= 0;","wake <= 2'd2; dz <= 0;"),(E,"tgt <= start; wake","tgt <= pc; wake"),(E,"tgt <= comp ? pc_n :","tgt <="),(E,"taken ? fetch_d1[5:0] : fetch_d0[5:0]","fetch_d0[5:0]"),

(E,"out_v = (out_v & ~sm) | sv","out_v = out_v | sv"),(E,"isum > 7'd32 ?","isum > 7'd33 ?"),(E,"osum > 7'd32 ?","osum > 7'd40 ?"),(E,"(crc_out || a[8:5] == 4'd7)","(crc_out)"),
(E,"isum >= {1'b0, ithr}","isum > {1'b0, ithr}"),(E,"ocnt_n >= othr && !tx_empty","ocnt >= othr && !tx_empty"),(E,"if (a[11:10] != 0)","if (a[11] != 0)"),(E,"div == 0 ? 16'd0 : div - 16'd1","div"),(E,"4'd0 - in_base","4'd0 + in_base"),(E,"isr_n = odat; icnt_n = n;","isr_n = odat; icnt_n = 0;"),
(E,"else begin osr_n = x; ocnt_n = 0; end","else begin osr_n = x; end"),(E,"(a[10] && icnt < ithr)","(a[10] && icnt <= ithr)"),(E,"irqwait_n = 1; stall = 1;","irqwait_n = 1;"),
(E,"side_count != 0) & (~side_opt | sd[4])","side_count != 0)"),(E,"(a[7] ? x : y)","(a[8] ? x : y)"),(E,"bub <= comp;","bub <= 0;"),(E,"taken ? fetch_d1 : fetch_d0","fetch_d0"),
(E,"out_right ? osr[0] : osr[31];\n          4'd9","osr[0];\n          4'd9"),(C,"(irq & ~c_all) | s_all","(irq | s_all) & ~c_all"),(C,"sync1 <= sync0","sync1 <= pads_in"),(C,"pin_oe & ~(od_mask & pin_out[7:0])","pin_oe & ~od_mask"),
(C,"for (i = 0; i < N; i = i + 1) begin\n      o_n","for (i = N-1; i >= 0; i = i - 1) begin\n      o_n"),(F,"push & ~full","push"),(F,"pop & ~empty","pop"),(F,"else if (flush) begin rp <= 0; wp <= 0;","else if (flush) begin")]
# Left out on purpose: dropping !stall from the WAIT IRQ clear is equivalent (it clears a flag that is already 0).
import sys as _s; M = [m for m in M if len(_s.argv) < 2 or m[0] == _s.argv[1]]
bad = 0
for f, a, b in M:
    t = (S/f).read_text(); assert t.count(a) >= 1, a
    d = pathlib.Path(tempfile.mkdtemp()); shutil.copytree(S, d/"src"); (d/"src"/f).write_text(t.replace(a, b, 1))
    rtl.build(d/"src", d/"obj", "-O1"); rtl.BIN = d/"obj/lockstep"
    test_rtl.replay = lambda b=d/"obj/lockstep": rtl.replay(b)
    rc, out = test_rtl.fuzz(1, 300, 300)
    if rc == 0:
        try: test_rtl.test_start_without_restart(); test_rtl.test_stop_and_resume()
        except AssertionError as e: rc, out = 1, str(e)
    shutil.rmtree(d)
    bad += rc == 0
    print("caught  " if rc else "SURVIVED", a[:60].replace("\n", " "), "|", out[:70] if rc else "", flush=True)
print(f"killed {len(M)-bad}/{len(M)}")
