# The chip on a ZedBoard

The submitted RTL, unchanged, runs in the FPGA of a ZedBoard at 60 MHz and drives two parts that are soldered to that board:
an ADAU1761 audio codec (I2C and I2S) and an SSD1306 display (SPI with a data/command pin). The chip's pins go straight to them.

**Status: simulated and built, not yet run on the board.** Results from the board will be added here.

| Vivado 2025.2, xc7z020-1 | |
|---|---|
| Timing at 60 MHz | met, 1.72 ns to spare |
| Look-up tables, registers | 8,325 (16 %), 7,924 (7 %), including the logic analyser and JTAG |
| Block RAM | 106 of 140, almost all of it for the music |

```
 PC, Vivado Tcl ── JTAG ── memory + host ── SPI ── chip ──┬── uio 0,1    I2C ── codec registers and memory ┐
                                                   │      ├── uio 2..4   I2S ── codec audio ── headphones  │ engine 0 takes turns,
                                     checker ──────┘      └── uio 5,6, uo 0..3  SPI ── display             ┘ engine 1 streams
```

- **Live protocol change.** Engine 1 streams audio without a pause while engine 0 is stopped, given another program and started
  again, back and forth between I2C and SPI.
- **An independent checker** in the FPGA rebuilds every audio frame from the pins, compares it with what the host sent, and
  measures every frame's length. One clock of disturbance shows as a frame that is not exactly 2560 clocks long.
- **The codec's memory** holds 9,216 bytes that can be read back, so I2C is measured by error counts and not by one register.

## Simulate it

Needs Verilator and Tcl. The script is the one used in the lab; only Vivado's JTAG commands are replaced. The codec and display
models are written from the data sheets and report any time limit that is broken.

```bash
zed/sim/build.sh                       # under a minute
tclsh zed/sim/run.tcl 1024 93184 20    # the full demo: under a minute. Prints what the display shows
```

## Build and run it

```bash
vivado -mode batch -notrace -source build.tcl   # in this folder, or double-click build.bat on Windows. No board needed
```

Then in Vivado's Tcl console, with the board on and its PROG connector plugged in: `source hw.tcl`, then `demo`, `soak 60` (minutes)
or `capture i2c` (also `display`, `i2s`).

| File | |
|---|---|
| `rtl/zed_sys.v` | everything that is simulated: chip, host, checker, memory. `zed_top.v` adds clocks, pads, JTAG and logic analyser |
| `rtl/zed_host.v`, `zed_i2s_check.v` | the host, which talks to the chip only through its SPI port; the checker |
| `lemma.tcl`, `demo.tcl`, `hw.tcl` | host library, demo, connection to the board |
| `gen.py`, `programs.tcl` | assembles the chip programs, so the lab needs no Python |
