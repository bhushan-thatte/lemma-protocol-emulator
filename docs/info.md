## How it works

Lemma is a programmable processor for pins. Two identical engines run small programs from a shared memory of 64
instructions, and each program is a protocol: UART, SPI, I2C, or one written after the chip was made. A host, such as the
RP2350 on the demo board, loads the programs over SPI and then exchanges 32-bit words with the engines through FIFOs.

**Time.** Each engine divides the clock by its own 16-bit divider to make a *tick*. An instruction takes one tick, plus its
own optional delay. A `wait`, or a FIFO that is empty or full, holds the engine until it can go on. Computed jumps take one
extra tick. After a start command an engine needs two clocks before its first tick.

**Registers in each engine**

| Register | Bits | Use |
|---|---|---|
| `x`, `y` | 32 | scratch and loop counters |
| `osr` | 32 | output shift register, filled from the TX FIFO |
| `isr` | 32 | input shift register, emptied into the RX FIFO |
| `timer` | 32 | counts ticks |
| `crc` | 32 | checksum with a programmable polynomial |

**Pins as seen by the engines**

| Engine pin | Chip pin | Direction |
|---|---|---|
| 0 to 7 | `uio[0]` to `uio[7]` | in and out, optionally open drain |
| 8 to 14 | `uo[0]` to `uo[6]` | out |
| 8 to 11 | `ui[0]` to `ui[3]` | in |
| 12 | `ui[7]` | in |

Inputs pass through a two-stage synchronizer, so an engine sees a pin as it was two clocks earlier. When both engines
write one pin on the same clock, engine 1 wins.

### Instruction set

A word is 20 bits: `[19:17]` operation, `[16:12]` delay and side-set, `[11:0]` operand. The five delay bits are shared:
side-set, a pin change that happens together with the instruction, takes its bits from the top and the delay keeps the rest.
Every 20-bit word has defined behaviour.

| Op | Instruction | Operand bits | Effect |
|---|---|---|---|
| 0 | `jmp [cond] addr` | `[11:6]` condition, `[5:0]` address | jump if the condition holds |
| 1 | `wait 0/1 pin/gpio/irq n` | `[11]` level, `[10:9]` source, `[4:0]` index | hold until the source has that level. `pin` counts from `in_base`; `wait 1 irq` also clears the flag |
| 1 | `wait timer [reload]` | `[11]` reload, `[10:9]` = 3 | hold until timer ≥ `y`. `reload` then subtracts `y`, which keeps the phase even when late |
| 2 | `in src n` | `[8:5]` source, `[4:0]` count (0 = 32) | shift bits into `isr` |
| 3 | `out dst n` | `[8:5]` destination, `[4:0]` count (0 = 32) | shift bits out of `osr` |
| 4 | `push [iffull] [noblock]` | `[11]` = 0, `[10]` iffull, `[9]` block | `isr` to the RX FIFO |
| 4 | `pull [ifempty] [noblock]` | `[11]` = 1, `[10]` ifempty, `[9]` block | TX FIFO to `osr`. `noblock` on an empty FIFO copies `x` |
| 5 | `mov dst [!/::]src` | `[11:8]` destination, `[5:4]` operation, `[3:0]` source | copy, invert (`!`) or reverse the bits (`::`) |
| 6 | `irq set/clear/wait n` | `[11:10]` mode, `[2:0]` flag | `wait` sets the flag, then holds until someone clears it |
| 7 | `set dst value` | `[8:5]` destination, `[4:0]` value | write a small constant to `pins`, `pindirs`, `x` or `y` |

Conditions 0 to 9: always, `!x`, `x--`, `!y`, `y--`, `x!=y`, `pin` (`jmp_pin` is high), `!osre` (bits left in `osr`),
`osrb` (the next output bit is 1), `txne` (the TX FIFO has a word). `x--` tests first, then subtracts.

Locations 0 to 9: `pins`, `x`, `y`, `null`, `isr`, `osr`, `timer`, `crc`, `pindirs`, `pc`. `in` and `mov` read 0 to 7. `out`
writes all except `osr` and `timer`. `mov` writes all. `out crc` takes one bit at a time.

The assembler is `tools/asm.py`. A program file also holds its configuration (`.cfg`, `.side_set`, `.wrap_target`, `.wrap`),
so one file describes a whole protocol. `prog/` has thirteen examples, with the FIFO format of each in its first lines.

### Host port

SPI mode 0, most significant bit first. SCK runs up to clk/4 for writes and clk/6 for reads. A frame is one command byte, then
any number of 32-bit words until `CS_n` rises. Reads have one dummy byte after the command. `e` is the engine number.

| Command | Words |
|---|---|
| `0x10` load program | `[29:24]` address, `[19:0]` instruction |
| `0x2e` configure engine | configuration words 0, 1, 2, 3, 4 in order |
| `0x30` pins | `[31:24]` open-drain mask, `[23:16]` output enable, `[14:0]` output value |
| `0x40` control | `[31]` clear errors, `[23:16]` empty FIFOs, `[15:8]` restart, `[7:0]` run; one bit per engine |
| `0x50` flags | `[15:8]` clear, `[7:0]` set |
| `0x6e` send | words for the TX FIFO. MISO = 1 after a word means there is room for another |
| `0x8e` receive | words from the RX FIFO; an empty FIFO reads 0 and sets an error bit |
| `0x90` status | word 0: `[31:24]` flags, `[15:12]` RX read while empty, `[11:8]` TX written while full, `[7:4]` stalled, `[3:0]` running. Word 1: FIFO levels, one byte per engine, RX in the high half |
| `0xA0` identity | `4C 45 4D` ("LEM"), then the number of engines |

| Configuration word | Fields |
|---|---|
| 0 | `[15:0]` clocks per tick |
| 1 | `[5:0]` wrap bottom, `[13:8]` wrap top, `[21:16]` start address |
| 2 | `[3:0]` out base, `[7:4]` out count, `[11:8]` set base, `[14:12]` set count, `[19:16]` side base, `[22:20]` side count, `[23]` side optional, `[24]` side drives directions, `[31:28]` in base |
| 3 | `[3:0]` jump pin, `[8:4]` pull threshold, `[13:9]` push threshold (0 = 32), `[16]` out shifts right, `[17]` in shifts right, `[18]` autopull, `[19]` autopush, `[20]` CRC follows `out`, `[21]` CRC follows `in` |
| 4 | `[31:0]` CRC polynomial, reflected |

Stop an engine before changing its configuration. `verif/rtl.py` has `cfgwords()`, which builds these words from an assembled
program, and `test/test.py` has a complete host.

## How to test

1. Run the clock at 60 MHz, or slower, and reset the chip. Reset clears the program memory, so programs must be loaded after it.
2. Send `0xA0`, a dummy byte, and read 32 bits. The answer is `4C 45 4D 02`.
3. Connect `uio[0]` to a USB-serial adapter's RX pin. Load `prog/uart_tx.lem` as engine 0: program words with `0x10`,
   configuration with `0x20`, pins with `0x30` (`0x00010001`: drive `uio[0]` high), then control `0x00000101` with `0x40`. Set the divider to 65 for about 115,200 baud
   at 60 MHz (one bit is 8 ticks).
4. Send the byte `0x41` as one word with `0x60`. The adapter shows `A`.

`test/test.py` does all of this in simulation for UART, SPI, I2C and Ethernet, through the chip's pins only.

## External hardware

None for step 2. For real protocols, whatever you want to talk to. Open-drain buses (I2C, 1-Wire, PS/2) need pull-up resistors
to 3.3 V, typically 4.7 kΩ. USB and Ethernet need their usual external parts.
