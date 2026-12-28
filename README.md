![](../../workflows/gds/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/verify/badge.svg) ![](../../workflows/formal/badge.svg) ![](../../workflows/docs/badge.svg)

# Lemma: a protocol emulator whose programs come with proofs

Lemma is a small programmable chip that speaks wire protocols. UART, SPI and I2C are not circuits in it. They are short
programs, loaded after the chip is made. It runs 23 so far, and **16 of them were written after the hardware was designed**, among them
a CAN bus node, JTAG, SWD, I2S audio, and the target side of SPI and I2C. None needed a hardware change, and one engine can be given a new protocol
while the other keeps working.

What is new is what can be said about such programs. **The engine is proved to follow its
instruction set for every possible program, and a program can then be proved correct against its protocol's rules**, on the
chip's real RTL, for all data and all clock dividers. A lemma is a small proved fact that bigger things are built on, and
that is the idea here.

| | |
|---|---|
| Process, size | IHP 130 nm CMOS5L, 8x4 Tiny Tapeout tiles, 25,362 cells |
| Engines | 2, independent, sharing a 64-word program memory |
| Clock | 60 MHz; the layout reaches 66.0 MHz at 1.08 V, 125 °C and 100.2 MHz at 1.2 V, 25 °C |
| Proved hardware | the engines follow their instruction set for every program, setting and input; the FIFOs, pins, flags and host port are proved too |
| Proved programs | UART transmit and receive, SPI master (mode 0), I2C master, SWD host |
| Tested programs | 23, from 3 to 47 instructions each; 16 were added after the hardware |
| Tiny Tapeout flow | layout, precheck and gate-level tests all pass |

- [Datasheet](docs/info.md): pins, instruction set, registers, host commands
- [`prog/`](prog): the protocol programs · [`formal/`](formal): the proofs · [`verif/`](verif), [`test/`](test): the tests

## The problem

A test can show that a protocol program works for the bytes, baud rate and host timing that somebody tried. Bugs live in
the cases nobody tried: a word that arrives one clock before a stop bit ends, or a slow device that holds the I2C clock
low at just the wrong moment. For a chip whose whole purpose is to run programs written later, "the hardware is correct"
is only half an answer. The question that matters is whether *this program on this hardware* obeys the protocol.

## The chip

```mermaid
flowchart LR
  H[Host, SPI] --> C[Command port]
  C --> M[Program memory<br/>64 x 20 bits]
  C <--> F0[FIFOs, 4 x 32 each way]
  C <--> F1[FIFOs, 4 x 32 each way]
  M --> E0[Engine 0]
  M --> E1[Engine 1]
  F0 <--> E0
  F1 <--> E1
  E0 <--> P[15 pins out, 13 pins in]
  E1 <--> P
  E0 <-. 8 shared flags .-> E1
```

The engine will look familiar if you know the RP2040's PIO, which it is openly modelled on: eight instructions, two
scratch registers, two shift registers, and an optional delay and pin change attached to any instruction. An
instruction takes one tick unless it waits for something, and a tick is 1 to 65,535 clocks. These parts go beyond PIO:

| Addition | Why it is there |
|---|---|
| A 32-bit timer, with `wait timer reload` | Waits until a deadline, then sets the next one from the deadline and not from "now", so a late instruction does not shift later bits |
| A CRC register with a free polynomial, fed as bits pass | Ethernet's and USB's checksums cost no instructions in the bit loop |
| `jmp osrb` and `jmp txne` | Branch on the next bit to send, or on "is there anything to send". USB bit stuffing and PS/2 need them |
| Computed jumps, `mov pc` and `out pc` | The data can choose the code path |
| An open-drain mask per pin | I2C, 1-Wire and PS/2 programs write plain 0 and 1 |
| Programs can be replaced on one engine while the other runs | One chip can change protocol without dropping the link it is serving |

MarcosAsh's [protocol-emulator](https://github.com/MarcosAsh/protocol-emulator), another entry in this competition, also
uses deadline-style waits.

A complete UART transmitter:

```
.side_set 1 opt
  pull side 1 [7]       ; stop bit, or idle while the FIFO is empty
  set x 7 side 0 [7]    ; start bit
bit:
  out pins 1
  jmp x-- bit [6]
```

## Protocols

| Program | Instructions | How it was checked |
|---|---|---|
| UART transmit | 4 | **proof**, tests |
| SPI master, mode 0, full duplex | 3 | **proof**, tests |
| I2C master: repeated START, ACK, clock stretching | 20 | **proof**, tests |
| UART receive | 11 | **proof**, tests |
| UART receive, finds the baud rate itself | 28 | tests |
| USB low-speed transmit: NRZI, bit stuffing, CRC16 | 20 | tests |
| USB low-speed receive: clock recovery, unstuffing, end of packet | 34 | tests, **added after the RTL** |
| 10BASE-T Ethernet transmit: Manchester, CRC32 | 23 | tests |
| 10BASE-T Ethernet receive: clock recovery, CRC32 | 14 | tests, **added after the RTL** |
| WS2812 LEDs | 4 | tests, **added after the RTL** |
| SWD (ARM debug) host, read and write | 7 | **proof**, tests, **added after the RTL** |
| 1-Wire master | 19 | tests, **added after the RTL** |
| PS/2 host, both directions | 24 | tests, **added after the RTL** |
| I2S audio master, full duplex | 14 | tests, **added after the RTL** |
| SPI display with a data/command pin | 8 | tests, **added after the RTL** |
| SPI master, modes 1, 2 and 3 | 3 each | tests, **added after the RTL** |
| JTAG host | 6 | tests, **added after the RTL** |
| SPI target, up to 3 MHz | 19 | tests, **added after the RTL** |
| I2C target, up to 1 MHz | 47 | tests, **added after the RTL** |
| CAN 2.0 receive with CRC check and acknowledge, up to 1 Mbit/s | 46 | tests, **added after the RTL** |
| CAN 2.0 transmit with arbitration, up to 1 Mbit/s | 18 | tests, **added after the RTL** |

### Protocols the chip was not built around

WS2812, SWD, 1-Wire and PS/2 were written against RTL that was already committed (`3c551e4`), and they needed no hardware change:
commit `63620c9`, which adds them, touches only programs and tests. (The RTL changed once more
later, to reach 60 MHz, and the same programs still pass.) They stress different things. WS2812 carries data in
pulse widths with no clock. SWD turns its data line around in the middle of a transfer. PS/2 follows a clock made by the
other side. 1-Wire mixes 480 µs and 6 µs pulses on one wire. PS/2 and SWD had been listed as possible protocols from the
start, so the honest claim is "added without touching the hardware", not "never thought of".

USB and Ethernet receive came after the hardware was frozen (tag `hardware-freeze`). Both recover the sender's clock from its
edges. In simulation the USB receiver accepts a clock that is 5% off, where the standard asks for 1.5%. The Ethernet one has only six
clocks per bit and accepts edges up to 8 ns early or late. Together with the two transmitters, both of the competition's stretch
protocols work in both directions, each pair looped back through the pins of one chip in the tests.

I2S and the display program were also written after the freeze, for the parts on a ZedBoard. The [board design](zed) connects the
unchanged chip to them. One engine streams audio while the other switches between I2C and SPI, and a checker in the FPGA compares
every audio frame. This has been simulated with the lab's own script and built for the FPGA, where it
meets timing at 60 MHz. It has not yet been run on the board.

The last group plays the other side. As a target the chip has to follow a clock it does not make, and be ready for the unexpected.
The SPI target drops a byte that is cut short and starts the next frame clean. The I2C target finds START and STOP at any
point, leaves other devices' traffic alone, and holds the clock until its host has decided what to answer, so the host can imitate
any device, at any number of addresses. Its test plays a memory at two addresses.

CAN was the last and the hardest. The two programs run together, one per engine, and fill the program memory exactly: 46 + 18 = 64.
The transmitter falls silent within one bit when another node wins the bus. The receiver removes stuffed bits, stays in step with
the sender's edges, and drives the acknowledge slot itself, only if the CRC register has come out right. A node must not acknowledge
its own frame, and that needs no instruction: the host asks for one bit too many, and the CRC cannot match. In simulation, against
independent nodes with clocks up to 1.5% off, it handles standard, extended and remote frames, lost arbitration, and broken frames. The host
builds outgoing frames, checksum and stuffing included, and must look in every 3 µs at 1 Mbit/s. Error frames and error counters are not implemented.

SWD then went all the way: its [specification](formal/swd.sv) was written after the hardware was frozen, and the program is
proved against it. A new protocol can get the same treatment as the ones the chip was designed for.

## Proving the engine, for every program

A chip that will run programs nobody has written yet needs a promise about all of them. [`formal/isa.sv`](formal/isa.sv)
describes one clock of the instruction set in plain arithmetic, written from the datasheet and not from the RTL. The proof
says that on every clock the engine does exactly that: every register, every pin and flag it writes, every FIFO word.

The program memory holds *any* 64 words, so all programs are covered at once, including reserved instructions. So is every
configuration, pin input, FIFO state, and host start, stop or restart. It takes about two and a half minutes. The assumptions are few: the
memory does not change under a running program, settings change only while the engine is stopped, and side-set fits in its five
bits. Two more proofs cover the rest of the chip:

- [`formal/core.sv`](formal/core.sv): program memory, FIFOs, the merging of both engines' pins, open drain, flags, start and stop.
  Here the engines are replaced by stand-ins whose outputs can do anything, so it holds whatever the engines do.
- [`formal/host.sv`](formal/host.sv): the host's SPI port, from its pins inward. Every completed word does exactly one thing, once, with
  the right data; a frame may be cut short at any bit; every bit read back is right. SCK is assumed to stay within its limit.

| Proof | Planted bugs | Rejected | Time |
|---|---|---|---|
| Engine | 41 | 41 | 2 minutes |
| Core | 14 | 14 | 1 minute |
| Host port | 32 | 32 | 20 seconds |

Writing them also exposed an error in the specification: the first description of a restart was wrong, and the solver showed the exact clock where the engine
and the text disagreed. The proofs run on GitHub for every change, in the [formal workflow](../../actions/workflows/formal.yaml).

## Proving a program

Three things meet in one formal model: the specification, the compiled program, and the unmodified RTL.

1. **The specification sees only the wires.** This is part of the I2C one ([`formal/i2c_master.sv`](formal/i2c_master.sv)):

   ```verilog
   s_bit:    assert (!bitend || (expect && pmsda == q[0][4'd8 - nb]));   // the right bit, MSB first, for the whole high time
   s_low:    assert (!rel || clu >= 10);           // SCL low time
   s_high:   assert (!fall || hlu >= 7);           // SCL high time, counted on the wire, so stretching never shortens it
   s_prompt: assert (wu < 33);                     // never hangs: 33 ticks without progress only if a device holds SCL
   ```

2. **Everything else is free.** The solver chooses the data, when the host writes, the clock divider (all 16 bits of it),
   and, for I2C, what every other device on the bus does, within the I2C rules.
3. **Induction makes it unbounded.** The proof covers runs of any length, not the first few hundred clocks.

Induction needs extra facts that tie the engine's registers to the protocol's progress. Those hints are proved along
with everything else, so **a wrong hint can make a proof fail, but it cannot make a false one pass**.

### Three techniques that made it practical

**One small proof per fact.** The SPI proof first ran out of time as one problem. [`formal/split.py`](formal/split.py) turns
it into one problem per assertion: *if every assertion held on the previous clock, and the earlier ones in the list hold
now, then this one holds now.* Together with the starting state this is the same theorem, by induction over (clock, position
in the list). What had timed out after five minutes took under two. The I2C proof is 88 such problems and takes 5 to 10
minutes on two CPU cores.

**A stopwatch that counts ticks.** Timing rules such as "at least 10 ticks low" multiply a constant by an unknown divider,
which is hard for a solver. [`formal/age.vh`](formal/age.vh) keeps the time as *whole ticks + leftover clocks*, so every
timing rule becomes a comparison with a small constant and still holds for every divider.

**Asking as little as possible of the other side.** The UART receiver's proof does not model a sender with an exact baud rate. It only
asks that the line show the right value for one tick near the middle of each bit, and lets it do anything in between. That one
assumption covers senders about 4% fast or slow, jitter and glitches together.

### Are the proofs meaningful?

A proof can pass because its assumptions rule out everything interesting. So each one also has to show a complete transfer
that satisfies them, and it has to reject broken designs:

| Proof | Broken versions tried | Result |
|---|---|---|
| UART transmit | 8 | 8 refuted with a concrete failing run |
| UART receive | 12 | 9 refuted; 2 rejected without a concrete run; 1 still proved, because a valid frame never exercises it |
| SPI | 12 | 10 refuted; 2 still proved, and rightly so: they cannot change this program's pins |
| I2C | 10 | 9 refuted, including "ignores clock stretching"; 1 rejected without a concrete run |
| SWD | 15 | 13 refuted; 1 rejected without a concrete run; 1 still proved, because it cannot change this program's pins |

### What the proofs do not cover

- Each program proof is about one engine, starting from the state after its program has been loaded.
- SPI: mode 0, and the host empties the receive FIFO before it fills. I2C adds: one master, devices that follow the I2C
  rules, and a host that opens each transaction with START.
- UART receive: the sender's frames are valid. Broken ones (a low stop bit) are covered by tests.
- SWD: the proof is about runs of bits: right values, right direction, right clock, right reply. Putting runs together into
  requests, acknowledges and parity is the host's job, and tests cover that. Replies need a divider of at least 2.
- Digital behaviour. Pad delay and signal quality are not in the model.

## Everything else that was checked

| Method | What it catches | Result |
|---|---|---|
| Golden model in Python, against the RTL in Verilator | Any difference in any engine register, on any clock, for every program and for random programs | 174 of 174 tests pass |
| Device models that see only the wires and enforce timing limits | A program and its test sharing one misunderstanding | included in the 174 |
| Comparison with an independent PIO emulator | The golden model being wrong where Lemma and PIO agree | included in the 174 |
| Pin-level tests through the real host port | Loading, status, errors, pin wiring | 11 of 11, on RTL and on the final netlist |
| Hand-built arithmetic proved equal to `+`, `-`, `<` | Mistakes in the optimised adders | proved for all operands |

The tests were themselves evaluated by fault injection. Bugs were planted one at a time, and the tests were required to detect each one:

| Where | Planted | Caught |
|---|---|---|
| Engine, core, FIFO, arithmetic RTL | 48 | 48 |
| Host port and top level | 32 | 32 |
| Golden model | 27 | 27 |
| WS2812, 1-Wire, PS/2, SWD, USB and Ethernet receive programs | 47 | 47 |
| I2S, display, JTAG, SPI modes 1 to 3, SPI and I2C target, CAN programs | 401 | 401 |

These are the final numbers, and the first ones were worse. The first host-port round missed 12 bugs, and most of those
were real holes: nothing checked an aborted transfer, or how the dedicated pins were wired. The chip was right, the tests
were not good enough, and both now have tests. Changes that
cannot be seen at the pins, or that keep the signals within the protocol's limits, are left out. The scripts in `verif/` list them for
the RTL, the host port and the last group of programs; the bugs in the other programs were planted by hand. In that group, 74 more
changes only made a step a little longer, and the program still met its rated speed. The I2C target's first round missed cases too: its
controller never moved data together with the clock, and nobody had started the program in the middle of a transfer.

**Not checked:** real devices, other than through models written for this project; USB, Ethernet and CAN line electronics.

## Reaching 60 MHz

The first two-engine layout reached 46 MHz at the worst corner. The final one reaches 66 MHz. The main findings were:

- **Speed-oriented synthesis made the chip slower.** It produced a third more cells and up to twice the wire, and the wire
  cost more than the gates gained. Some layouts could not be routed at all. Area-oriented synthesis with a few wide
  operations [built by hand](src/lemma_arith.v) beat it on both counts.
- **Both possible next addresses live in registers.** A jump and a fall-through can then each start reading program
  memory at the beginning of the clock.
- **The kit has no wire data for placement.** The tool took long wires for free and left the smallest gates driving them.
  Supplying resistance and capacitance from the related SG13G2 kit turned -1.28 ns of slack into +1.45 ns on the same RTL.
- **Two engines, not three.** Three engines overflowed the routing budget and hit a router error whose cause was not found.

Several early explanations proved wrong (timing-driven placement, antenna jumpers, a repair step). Each was settled by changing a single
setting and repeating the run.

## Team

Bhushan Thatte (project lead) and Yash Kothari.

## Use of AI tools

Claude, a large language model developed by Anthropic, was used throughout this work. The project goal, the overall direction and the
specification were set or approved by the team, who also made the submission decisions. Under that direction, the model was used to
write the RTL, software tools, protocol programs, tests, formal specifications and documentation, and to analyse the layout results.

Correctness is therefore not argued from authorship. The main claims rest on evidence that can be reproduced independently: formal
proofs checked by a solver, comparison of the RTL with a separate reference model on every clock cycle, and fault injection to measure
whether the tests and proofs detect errors.

## Run it yourself

```bash
pip install "pytest>=9.0.2,<10" rp2040-pio-emulator==0.88.0      # Python 3.13, plus Verilator 5
python -m pytest -q verif              # golden model, programs, RTL comparison: about a minute

pip install -r test/requirements.txt   # in its own virtual environment (it pins an older pytest); plus Icarus Verilog
cd test && make -B && cd ..            # pin-level tests: a few seconds

zed/sim/build.sh && tclsh zed/sim/run.tcl 1024 93184 20   # the board demo, simulated: under a minute; plus Tcl

python verif/mutate_rtl.py             # plant 48 bugs in the RTL: about 5 minutes
python verif/mutate_host.py            # plant 32 bugs in the host port: about 4 minutes
python verif/mutate_prog.py            # plant 401 bugs in the last ten programs: about 10 minutes

pip install yowasp-yosys yices-solver  # plus SymbiYosys (sby)
python formal/arith.py                 # seconds
python formal/hw.py isa                # the engine, for every program: about 2 minutes
python formal/hw.py core               # everything around the engines: about a minute
python formal/hw.py host               # the host's SPI port: under a minute
python formal/prove.py uart_tx         # about 2 minutes
python formal/prove.py uart_rx         # about 5 minutes
python formal/prove.py spi_master      # about 2 minutes
python formal/prove.py swd             # about 2 minutes
python formal/prove.py i2c_master      # 5 to 10 minutes
```

To see a proof fail, change a delay in `prog/i2c_master.lem` and run the last line again.

## License

Apache 2.0, see [LICENSE](LICENSE).
