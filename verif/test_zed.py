"""The board demo: the lab's own Tcl script against the board's RTL and models of the codec and the display."""
import os, pathlib, shutil, subprocess, sys, pytest
Z = pathlib.Path(__file__).resolve().parent.parent/"zed"; sys.path.insert(0, str(Z))
pytestmark = pytest.mark.skipif(not (shutil.which("verilator") and shutil.which("tclsh")), reason="needs verilator and tclsh")
@pytest.fixture(scope="module")
def sim(): subprocess.run([str(Z/"sim/build.sh")], check=True, capture_output=True)
def run(*a, **env): return subprocess.run(["tclsh", str(Z/"sim/run.tcl"), *map(str, a)], capture_output=True, text=True, env={**os.environ, **env}, timeout=600)
def test_programs_are_current():
    import gen
    assert (Z/"programs.tcl").read_text() == gen.text(), "run zed/gen.py"
@pytest.mark.parametrize("swap", range(4))
def test_demo(sim, swap):
    """swap: whether Vivado hands over burst words first-to-last or last-to-first, for writes and for reads"""
    r = run(60, 512, 4, SWAP=str(swap), GAP=str([2000, 30, 500, 9000][swap])); print(r.stdout, r.stderr)
    assert r.returncode == 0 and "7 checks, 0 failed" in r.stdout and f"write {swap & 1}, read {swap >> 1}" in r.stdout
