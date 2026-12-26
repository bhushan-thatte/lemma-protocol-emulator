// Reads records from stdin, drives the RTL, compares every state word after every clock.
#include "Vtb_core.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
static Vtb_core d; static uint32_t w[64];
static bool rd(int n) { return fread(w, 4, n, stdin) == (size_t)n; }
static void clk() { d.clk = 0; d.eval(); d.clk = 1; d.eval(); }
static void idle() { d.imem_we = d.cfg_we = d.pin_we = d.ctrl_we = d.hset = d.hclr = d.tx_push = d.rx_pop = 0; }
int main() {
  const char *nm[] = {"pc","x","y","isr","osr","icnt","ocnt","crc","timer","delay","ir/bub/stall/irqwait","txcount","rxcount","rxhead"};
  uint64_t clocks = 0, runs = 0;
  while (rd(1)) switch (w[0]) {
    case 0: idle(); d.pads_in = 0; d.rst_n = 0; clk(); d.rst_n = 1; clk(); runs++; break;
    case 1: rd(2); d.imem_we = 1; d.imem_addr = w[0]; d.imem_data = w[1]; clk(); idle(); break;
    case 2: rd(3); d.cfg_we = w[0]; d.cfg_addr = w[1]; d.cfg_data = w[2]; clk(); idle(); break;
    case 3: rd(1); d.pin_we = 1; d.cfg_data = w[0]; clk(); idle(); break;
    case 4: rd(2); d.tx_push = w[0]; d.tx_data = w[1]; clk(); idle(); break;
    case 5: rd(1); d.ctrl_we = 1; d.cfg_data = w[0]; clk(); idle(); clk(); clk(); break;   // the model's log begins at the first tick
    case 6: {
      rd(39); idle();
      d.pads_in = w[0]; d.hset = w[1]; d.hclr = w[2]; d.tx_push = w[3]; d.tx_data = w[4]; d.rx_pop = w[5];
      d.ctrl_we = w[6]; d.cfg_data = w[7];
      d.imem_we = w[8] >> 31; d.imem_addr = w[8] >> 24 & 63; d.imem_data = w[8] & 0xFFFFF; clk(); clocks++;
      for (int i = 0; i < 30; i++) if (d.st[i] != w[9 + i]) {
        printf("MISMATCH run %lu clock %lu %s%d %s rtl=%08x model=%08x\n", runs, clocks, i < 28 ? "engine" : "chip", i / 14, i < 28 ? nm[i % 14] : i == 28 ? "irq/pins" : "oe", d.st[i], w[9 + i]);
        return 1; }
      break; }
    default: printf("bad record\n"); return 2;
  }
  printf("ok runs=%lu clocks=%lu\n", runs, clocks);
}
