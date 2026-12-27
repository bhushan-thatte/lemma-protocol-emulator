// The board without the board: the real host and chip RTL, plus models of the codec and the display written from their data
// sheets. The models see only wires and stop with an error when a data-sheet time limit is broken. Commands come on stdin.
#include "Vzed_sys.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>
typedef unsigned long long u64;
static Vzed_sys *d; static u64 now_; static std::vector<std::string> errs;
static void bad(const char *m) { char b[200]; snprintf(b, 200, "%s at clock %llu", m, now_); if (errs.size() < 20) errs.push_back(b); }
static const double NS = 1000.0/60;
#define NEED(t, ns, what) if ((t)*NS < (ns)) bad(what)

struct Codec {                                                  // ADAU1761: I2C control port and I2S input
  int scl = 1, sda = 1, drive = 1, st = 0, n = 0, sh = 0, rw = 0, adr = 0, nb = 0, sub = 0, buf = 0; bool ackd = false, on = false;
  u64 tr = 0, tf = 0, tsda = 0, tstart = 0, tstop = 0; int flip = 0; u64 nbytes = 0;
  unsigned char reg[0x200] = {0}, pram[4096] = {0}, prog[5120] = {0};
  int width() { return adr < 0x400 ? 4 : adr >= 0x800 && adr < 0xC00 ? 5 : adr == 0x4002 ? 6 : 1; }
  unsigned char *at(int b) {
    static unsigned char hole; hole = 0;
    if (adr < 0x400) return &pram[adr*4 + b];
    if (adr >= 0x800 && adr < 0xC00) return &prog[(adr - 0x800)*5 + b];
    if (adr >= 0x4000 && adr < 0x4200) return &reg[adr - 0x4000];
    return &hole;
  }
  bool core() { return reg[0] & 1; }
  void access() { if (!core() && adr != 0x4000 && adr != 0x4002) bad("codec: access before the core clock is on");
                  if (adr < 0xC00 && !(reg[0xF5] & 1)) bad("codec: RAM access with the DSP off"); }
  void step(int c, int a) {
    if (c && scl && a != sda) {                                 // START or STOP
      if (!a) { NEED(now_ - tr, 600, "I2C start set-up"); if (tstop) NEED(now_ - tstop, 600, "I2C bus free"); st = 1; n = 0; sh = 0; tstart = now_; }
      else { NEED(now_ - tr, 600, "I2C stop set-up"); st = 0; tstop = now_; }
      drive = 1;
    } else if (c && !scl) {                                     // rise: sample
      NEED(now_ - tf, 1300, "I2C clock low time"); NEED(now_ - tsda, 100, "I2C data set-up"); tr = now_;
      if (st) {
        if (n < 8) { sh = (sh << 1 | a) & 255; n++; }
        else { n = 9; ackd = !a; }
      }
    } else if (!c && scl) {                                     // fall: change the data line
      if (tstart > tr) NEED(now_ - tstart, 600, "I2C start hold"); else NEED(now_ - tr, 600, "I2C clock high time");
      tf = now_; drive = 1;
      if (st == 1 && n == 8) { if (sh >> 1 == 0x3B) { rw = sh & 1; drive = 0; nb = rw ? 2 : 0; buf = 0; } else st = 0; }
      else if (st == 2 && n == 8) {
        drive = 0;
        if (nb < 2) { if (!nb) sub = sh << 8; else { sub |= sh; adr = sub; buf = 0; } nb++; }
        else { access(); *at(buf) = sh; nbytes++; if (adr == 0x4000 || core()) on = core(); if (++buf == width()) { buf = 0; adr++; } }
      } else if (n == 9) {
        n = 0; sh = 0;
        if (st == 1) st = rw ? 3 : 2; else if (st == 3 && !ackd) st = 4;
        if (st == 3) { access(); buf_out = *at(buf); nbytes++; if (++buf == width()) { buf = 0; adr++; } drive = buf_out >> 7 & 1; }
      } else if (st == 3 && n < 8) drive = buf_out >> (7 - n) & 1;
      if (st == 3 && n == 8) drive = 1;
    }
    if (a != sda) tsda = now_;
    scl = c; sda = a;
  }
  int buf_out = 0;
  // I2S input: data and LRCLK sampled on the rising edge, sample starts one bit after LRCLK
  int b = 0, lr = 0, bits = 99; unsigned w = 0; u64 tb = 0, tch = 0; int psd = 0, plr = 0; std::vector<short> pcm;
  void i2s(int sd, int bc, int l) {
    if (sd != psd || l != plr) { if (now_ - tb < 1 && tb) bad("I2S hold"); tch = now_; psd = sd; plr = l; }
    if (bc && !b) {
      NEED(now_ - tch, 5, "I2S set-up"); tb = now_;
      if (bits < 16) { w = w << 1 | sd; if (++bits == 16 && (reg[0xF9] & 3) == 3 && reg[0xF2] == 1 && (reg[0xFA] & 1)) pcm.push_back((short)w); }
      else if (bits < 99) bits++;
      if (l != lr) { bits = 0; w = 0; }
      lr = l;
    }
    b = bc;
  }
} codec;

struct Oled {                                                   // SSD1306, 128x32, horizontal addressing
  unsigned char ram[8][128] = {{0}}; int sck = 0, n = 0, sh = 0, dc = 0, col = 0, page = 0, c0 = 0, c1 = 127, p0 = 0, p1 = 7, need = 0, mode = 2;
  std::vector<int> cmd; bool lit = false, pump = false, wasres = false; int mux = 63, com = 0x12, contrast = 0x7F; u64 tr = 0, tmo = 0, tdc = 0, tvbat = 0; int pmo = 0, pdc = 0; u64 nbytes = 0;
  int args(int c) { if (c == 0x21 || c == 0x22) return 2; if (c == 0x20 || c == 0x81 || c == 0xA8 || c == 0xD3 || c == 0xD5 || c == 0xD9 || c == 0xDA || c == 0xDB || c == 0x8D) return 1; return 0; }
  void byte(int v) {
    nbytes++;
    if (dc) { if (!cmd.empty()) bad("display: data inside a command"); ram[page & 7][col & 127] = v;
      if (mode == 0) { if (col == c1) { col = c0; page = page == p1 ? p0 : page + 1; } else col++; } return; }
    cmd.push_back(v); if ((int)cmd.size() <= args(cmd[0])) return;
    switch (cmd[0]) {
      case 0x20: mode = cmd[1] & 3; break; case 0x21: c0 = col = cmd[1]; c1 = cmd[2]; break; case 0x22: p0 = page = cmd[1]; p1 = cmd[2]; break;
      case 0xAE: lit = false; break; case 0xAF: lit = true; if (!pump || !tvbat) bad("display: on without its supply"); else if ((now_ - tvbat)*NS < 1e6) bad("display: on too soon after VBAT"); break;
      case 0x8D: pump = cmd[1] == 0x14; break; case 0xA8: mux = cmd[1]; break; case 0xDA: com = cmd[1]; break; case 0x81: contrast = cmd[1]; break;
      case 0xD5: case 0xD3: case 0xD9: case 0xDB: case 0x40: case 0xA0: case 0xA1: case 0xC0: case 0xC8: case 0xA4: case 0xA6: case 0xE3: break;
      default: bad("display: unknown command"); }
    cmd.clear();
  }
  void step(int c, int mo, int dcn, int res, int vdd, int vbat) {
    if (mo != pmo) { if (sck && c) bad("display: data changed while the clock was high"); tmo = now_; pmo = mo; }
    if (dcn != pdc) { if (tr) NEED(now_ - tr, 15, "display: D/C hold"); tdc = now_; pdc = dcn; }
    if (vbat && !vdd) bad("display: VBAT without VDD");
    if (vbat && !tvbat) tvbat = now_; if (!vbat) tvbat = 0;
    if (!res || !vdd) { n = 0; cmd.clear(); lit = false; wasres = true; }
    else if (c && !sck) {
      if (tr) NEED(now_ - tr, 100, "display: clock period"); NEED(now_ - tmo, 15, "display: data set-up"); NEED(now_ - tdc, 15, "display: D/C set-up");
      if (!wasres) bad("display: used before a reset"); tr = now_; sh = (sh << 1 | mo) & 255; if (++n == 8) { n = 0; dc = dcn; byte(sh); }
    }
    sck = c;
  }
} oled;

static void clk() {
  int od = d->uio_oe, o = d->uio_out;
  int sda = ((od & 1) ? (o & 1) : 1) & codec.drive, scl = (od & 2) ? (o >> 1 & 1) : 1;
  if ((od & 1) && (o & 1)) bad("SDA driven high"); if ((od & 2) && (o & 2)) bad("SCL driven high");
  codec.step(scl, sda); codec.i2s(o >> 2 & 1, o >> 3 & 1, o >> 4 & 1);
  oled.step(o >> 6 & 1, o >> 5 & 1, d->oled_dc, d->oled_res_n, !d->oled_vdd_n, !d->oled_vbat_n);
  d->uio_in = (o & od & 0xFC) | scl << 1 | sda; d->i2s_sd_in = 0;
  d->clk = 0; d->eval(); d->clk = 1; d->eval(); now_++;
}
static unsigned lfsr = 1; static int rnd(int n) { lfsr = lfsr*1103515245 + 12345; return (lfsr >> 16) % n; }
int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv); d = new Vzed_sys; int gap = argc > 1 ? atoi(argv[1]) : 2000;
  d->rst_n = 0; for (int i = 0; i < 5; i++) clk(); d->rst_n = 1; for (int i = 0; i < 5; i++) clk();
  static char line[1 << 16];
  while (fgets(line, sizeof line, stdin)) {
    char *p = line + 1; unsigned a = 0;
    if (line[0] == 'w' || line[0] == 'r') { a = strtoul(p, &p, 16); int n = strtoul(p, &p, 10);
      if (line[0] == 'w') {
        std::vector<unsigned> v; for (int i = 0; i < n; i++) v.push_back(strtoul(p, &p, 16));
        d->awaddr = a; d->awlen = n - 1; d->awid = rnd(2); int id = d->awid; d->awvalid = 1; d->eval(); while (!d->awready) { clk(); d->eval(); } clk(); d->awvalid = 0;
        for (int i = 0; i < n; i++) { while (!rnd(3)) clk(); d->wdata = v[i]; d->wlast = i == n - 1; d->wvalid = 1; d->eval(); while (!d->wready) { clk(); d->eval(); } clk(); d->wvalid = 0; d->wdata = 0xDEADBEEF; d->eval(); }
        while (!rnd(3)) clk(); d->bready = 1; d->eval(); while (!d->bvalid) { clk(); d->eval(); } if (d->bid != id || d->bresp) bad("AXI write response"); clk(); d->bready = 0; printf("ok\n");
      } else {
        d->araddr = a; d->arlen = n - 1; d->arid = rnd(2); int id = d->arid; d->arvalid = 1; d->eval(); while (!d->arready) { clk(); d->eval(); } clk(); d->arvalid = 0; d->araddr = 0;
        for (int i = 0; i < n; i++) { while (!rnd(3)) clk(); d->rready = 1; d->eval(); while (!d->rvalid) { clk(); d->eval(); }
          if (d->rid != id || d->rresp || d->rlast != (i == n - 1)) bad("AXI read response"); printf("%08x", d->rdata); clk(); d->rready = 0; d->eval(); }
        printf("\n");
      }
      for (int i = 0, k = gap/2 + rnd(gap + 1); i < k; i++) clk();
    } else if (line[0] == 't') { u64 k = strtoull(p, 0, 10); while (k--) clk(); printf("ok\n"); }
    else if (line[0] == 'i') {                                  // what the display shows
      for (int y = 0; y < 32; y++) { for (int x = 0; x < 128; x++) putchar(oled.lit && oled.ram[y/8][x] >> (y & 7) & 1 ? '#' : '.'); putchar(y < 31 ? '/' : '\n'); }
    } else if (line[0] == 'e') { std::string s; for (auto &e : errs) s += e + "; "; printf("%s\n", s.empty() ? "none" : s.c_str()); }
    else if (line[0] == 's') printf("%llu %zu %llu %llu %d\n", now_, codec.pcm.size(), codec.nbytes, oled.nbytes, oled.lit);
    else if (line[0] == 'a') { char f[200]; sscanf(p, "%199s", f); FILE *o = fopen(f, "wb"); fwrite(codec.pcm.data(), 2, codec.pcm.size(), o); fclose(o); printf("ok\n"); }
    fflush(stdout);
  }
  return 0;
}
