"""Prove src/lemma_arith.v equal to plain - , + , < and != 0 for all operands (yosys SAT). usage: python3 formal/arith.py [rtl_dir]"""
import sys, pathlib, shutil, subprocess
R = pathlib.Path(__file__).resolve().parent.parent; src = sys.argv[1] if len(sys.argv) > 1 else R/"src"
r = subprocess.run([shutil.which("yowasp-yosys") or "yosys", "-p", f"read_verilog {src}/lemma_arith.v; read_verilog -sv -formal {R}/formal/arith.sv; setattr -mod -unset keep_hierarchy *; "
    "prep -top arith -flatten; chformal -lower; opt -full; sat -verify -prove-asserts -set-def-inputs -timeout 250 arith"], capture_output=True, text=True)
print("PROVED: arithmetic blocks equal the plain expressions" if r.returncode == 0 and "SUCCESS" in r.stdout else "NOT PROVED\n" + (r.stdout + r.stderr)[-700:]); sys.exit(r.returncode)
