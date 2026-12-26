"""Plant one bug at a time in the host port or top level; the pin-level tests in test/ must catch every one."""
import os, subprocess, pathlib, shutil, tempfile
R = pathlib.Path(__file__).resolve().parent.parent; H, T = "lemma_host.v", "project.v"
M = [(H,"sck_s[1] & ~sck_s[2]","~sck_s[1] & sck_s[2]"),(H,"bits == 5'd31 : bits == 5'd7","bits == 5'd30 : bits == 5'd7"),
(H,"widx + 3'd1 : 3'd0","widx : 3'd0"),(H,"if (wr) widx <= widx + 3'd1;",""),(H,"bits <= 0; widx <= 0; end\n      else","bits <= 0; end\n      else"),(H,"begin phase <= CMD; bits <= 0; widx <= 0; end\n      else","begin phase <= CMD; widx <= 0; end\n      else"),
(H,"(rx_has ? rx_sel : 32'd0)","rx_sel"),(H,"nidx[0] ? st1 : st0","nidx[0] ? st0 : st1"),(H,"nidx[0] ? st1 : st0","st0"),(H,"tx_room = ~tx_count[i*3 + 2]","tx_room = tx_count[i*3 + 2]"),(H,"tx_room = ~tx_count[i*3 + 2]","tx_room = 1"),(H,"cmd[7:4] == 4'h6 & tx_room","tx_room"),
(H,"word[6] ? DUMMY : DATA","DATA"),(H,"wr <= last & ~cmd[7];","wr <= last;"),(H,"bits == 5'd30 & is_rx & rvalid","bits == 5'd30 & is_rx"),(H,"bits == 5'd30 & is_rx & rvalid","bits == 5'd31 & is_rx & rvalid"),
(H,"rvalid <= is_rx & rx_has","rvalid <= is_rx"),(H,"st0[4 + i] = stalled[i]","st0[4 + i] = 0"),(H,"st0[i] = en[i]","st0[i] = 0"),(H,"st1[i*8 + 4 +: 3] = rx_count","st1[i*8 + 4 +: 3] = tx_count"),
(H,"if (ctrl_we && word[31])","if (ctrl_we)"),(H,"if (ctrl_we && word[31])","if (0)"),(H,"if (tx_push[k] && tx_count[k*3 + 2])","if (tx_push[k])"),(H,"is_rx && !rvalid && cmd[3:0] == k[3:0]","is_rx && !rvalid"),(H,"4'h2 & cmd[3:0] == j[3:0]","4'h2"),(H,"4'h6 & cmd[3:0] == j[3:0]","4'h6"),(H,"pop_now & cmd[3:0] == j[3:0]","pop_now"),
(H,"wr & cmd[7:4] == 4'h3","1'b0"),(H,"wr & cmd[7:4] == 4'h4;","wr;"),(H,"word[7:0]  : 8'd0","word[15:8]  : 8'd0"),
(T,"{ui_in[7], ui_in[3:0], uio_in}","{ui_in[3:0], ui_in[7], uio_in}"),(T,"assign uo_out[6:0] = pads_out[14:8]","assign uo_out[6:0] = {pads_out[14:12], pads_out[8], pads_out[10:9], pads_out[11]}")]
def survives(f, a, b):
    s = (R/"src"/f).read_text(); assert a in s, a
    d = pathlib.Path(tempfile.mkdtemp()); shutil.copytree(R, d/"r", ignore=shutil.ignore_patterns(".git", "work", "obj", "sim_build", "results.xml")); (d/"r/src"/f).write_text(s.replace(a, b, 1))
    t = d/"r/test"
    try: o = subprocess.run(["make"], cwd=t, env={**os.environ, "PWD": str(t)}, capture_output=True, text=True, timeout=25)
    except subprocess.TimeoutExpired: return False                          # a hang is a failure too
    finally: shutil.rmtree(d)
    assert "TESTS=" in o.stdout, "the tests did not run:\n" + (o.stdout + o.stderr)[-800:]
    return "FAIL=0" in o.stdout
# Left out on purpose, no difference at the pins: loading `word` during the command (32 more bits replace it), popping an
# RX word one bit earlier, and ignoring CS in `rise` (CS already resets the frame; only a same-clock race remains).
# Also left out: removing a synchronizer stage, whose purpose (metastability) does not exist in simulation.
if __name__ == "__main__":
    assert survives(H, "phase", "phase"), "the unbroken design must pass"
    from concurrent.futures import ThreadPoolExecutor
    with ThreadPoolExecutor(2) as ex: res = list(ex.map(lambda m: survives(*m), M))
    for m, ok in zip(M, res): print("SURVIVED" if ok else "caught  ", m[1][:55].replace("\n", " "), "->", m[2][:45].replace("\n", " "))
    print(f"killed {len(M) - sum(res)}/{len(M)}")
