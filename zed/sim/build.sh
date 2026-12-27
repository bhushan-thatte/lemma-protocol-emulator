#!/bin/sh
# Builds the simulated board (about 30 seconds). Needs Verilator.
cd "$(dirname "$0")" && verilator --cc --exe --build -O3 -CFLAGS -O2 -Wno-fatal -Wno-WIDTH --top-module zed_sys -Mdir obj \
  sim.cpp ../rtl/zed_sys.v ../rtl/zed_axi.v ../rtl/zed_host.v ../rtl/zed_ram.v ../rtl/zed_i2s_check.v ../../src/*.v
