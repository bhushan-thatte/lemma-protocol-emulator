## How it works

Lemma is a small programmable processor for pins. Each engine runs one instruction per tick from a shared
64-word instruction memory and can read pins, drive pins, wait for edges, times or flags, shift data
through 32-bit registers and FIFOs, and compute CRCs. No protocol is built into the chip: UART, SPI, I2C
and the rest are programs loaded over the host SPI port.

## How to test

Reset the chip, then talk to the host port (SPI mode 0, SCK up to clk/4 for writes and clk/6 for reads).
Send `0xA0`, a dummy byte, and read 32 bits: the answer starts with `4C 45 4D` ("LEM"). `test/test.py`
shows how to load each program in `prog/` and use it. Command formats are listed at the top of
`src/lemma_host.v`.

## External hardware

None for the self-checks. To talk to real devices, connect them to the engine pins.
