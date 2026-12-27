// UART receive, 8 data bits, no parity, 8 ticks per bit: the specification against the wire, then hints.
// The sender is free: any byte, any start time, on any clock. Its line must show the right value for ONE tick near the middle of
// each bit, and may do anything in between. So one proof covers slow and fast senders (about 4% either way), jitter and glitches.
// Part 1 is the claim. Part 2 is proved too, so a wrong hint can only make the proof fail.
// prove: split
// prove: cover-depth=175
// prove: idle-pads=1
`default_nettype none
module proof (
    input wire clk, input wire push, pop, input wire [31:0] data, input wire [12:0] pads, input wire [7:0] din);
  `include "glue.vh"
  wire line = pads[0];

  // ================= 1. SPECIFICATION =================
  // Time since the falling edge that began the latest frame, as {whole ticks, clocks}; it stops at 127 ticks.
  function [22:0] next(input [22:0] t); next = t[15:0] + 16'd1 < D ? t + 23'd1 : {t[22:16] == 127 ? 7'd127 : t[22:16] + 7'd1, 16'd0}; endfunction
  reg [22:0] t1 = {7'd75, 16'd0}, t2 = {7'd75, 16'd0};     // one and two clocks ago; power-up counts as the end of a frame
  reg [7:0] b1 = 0, b2 = 0; reg f1 = 0, f2 = 0; reg l1 = 1, l2 = 1;
  wire start = next(t1) >= {7'd77, 16'd0} && !line;        // a new frame may begin 77 ticks after the last one did (9.6 bits)
  wire [22:0] t = start ? 23'd0 : next(t1);
  wire [7:0] b = start ? din : b1; wire f = start | f1;     // the byte being sent; there has been a frame
  wire [6:0] u = t[22:16];
  // What has arrived. The chip sees its pins two clocks late, and so does this.
  reg [7:0] rq [0:4]; reg [2:0] rcnt = 0;
  wire due = f2 && t2 == {7'd75, 16'd0};                    // the stop bit has been reached: this byte is complete
  wire got = pop & (rxc != 0);
  integer i;
  always @(posedge clk) begin
    t1 <= t; t2 <= t1; b1 <= b; b2 <= b1; f1 <= f; f2 <= f1; l1 <= line; l2 <= l1;
    for (i = 0; i < 4; i = i + 1) if (got) rq[i] <= rq[i+1];
    if (due) rq[rcnt - {2'b0, got}] <= b2;
    rcnt <= rcnt + {2'b0, due} - {2'b0, got};
  end
  always @* begin
    // The sender's side of the bargain
    assume (u != 0 || !line);                               // the start bit stays low for a tick
    assume (!(u >= 11 && u < 75 && u[2:0] == 3) || line == b[(u - 11) >> 3]);     // bit k shows its value from tick 11+8k to 12+8k
    assume (u < 75 || start || line);                       // stop bit, then idle, until the next frame
    assume (rxc < 4);                                       // the host empties the RX FIFO before it fills
    // The claim: every byte arrives exactly once, in order, before 77 ticks are over, and nothing else ever does
    s_rxn:   assert (rcnt == rxc || (rcnt == rxc + 3'd1 && t2[22:16] >= 75 && t2[22:16] < 77));
    s_rxd:   assert (rxc == 0 || rx_head == {rq[0], 24'd0});
    s_quiet: assert (oe == 0);                              // the receiver never drives a pin
  end
`ifdef FAST
  reg [7:0] now = 0; always @(posedge clk) now <= now + 8'd1;
  always @* assume (pads[12:1] == 0 && !push && pop == (now == 100) && din == (now < 20 ? 8'h53 : 8'hA4)
    && line == (start ? 1'b0 : u == 0 ? 1'b0 : u < 8 ? 1'b0 : u < 72 ? b[(u - 8) >> 3] : (u < 80 || now < 10 || now > 170)));    // two frames back to back
  always @* c_two: cover (now > 100 && rxc == 1 && rx_head[31:24] == 8'hA4);
`endif

`ifndef SPEC_ONLY
  // ================= 2. HINTS =================
  wire [5:0] p = e_pc + 6'd0, d = e_delay + 6'd0;           // (a plain alias would be cut loose when prove.py connects e_pc)
  wire busy = p == 2 || p == 3 || p == 4 || p == 5 || p == 10;     // a start bit has been seen
  wire [6:0] j = 7'd7 - e_x[6:0];                           // data bit being waited for
  wire [6:0] K = p == 2 ? 7'd0 : p == 3 ? 7'd10 + (j << 3) - d : p == 4 ? 7'd11 + (j << 3) : p == 5 ? 7'd74 - d : 7'd75;      // ticks since it was seen
  wire [6:0] u2 = t2[22:16]; wire [15:0] r2 = t2[15:0];
  wire [3:0] n = p == 3 ? j[3:0] : p == 4 ? j[3:0] + 4'd1 : p == 5 || p == 10 ? 4'd8 : 4'd0;                   // bits in ISR
  integer k;
  always @* begin
    h_pc:    assert (p <= 5 || p == 10);
    h_ir:    assert (e_ir == (p == 0 ? e_ir0 : p == 1 ? e_ir1 : p == 2 ? e_ir2 : p == 3 ? e_ir3 : p == 4 ? e_ir4 : p == 5 ? e_ir5 : e_ir10));
    h_d:     assert (d <= (p == 3 ? (e_x == 7 ? 9 : 6) : p == 5 ? 6 : 0));
    h_x:     assert (!(p == 3 || p == 4) || e_x <= 7);
    h_oe:    assert (e_oe == 0);
    // the sender as it was one and two clocks ago
    h_r1:    assert (t1[15:0] < D && t2[15:0] < D);
    h_step:  assert (t1 == next(t2) || (p == 0 && t1 == t2) || (t1 == 0 && next(t2) >= {7'd77, 16'd0}));
    h_sy:    assert (e_sync0[0] == l1 && e_sync1[0] == l2);
    h_l1:    assert ((t1[22:16] != 0 || !l1) && (t1[22:16] < 75 || l1) && (!(t1[22:16] >= 11 && t1[22:16] < 75 && t1[18:16] == 3) || l1 == b1[(t1[22:16] - 7'd11) >> 3]));
    h_l2:    assert ((u2 != 0 || !l2) && (u2 < 75 || l2) && (!(u2 >= 11 && u2 < 75 && u2[2:0] == 3) || l2 == b2[(u2 - 7'd11) >> 3]));
    h_b:     assert (t1 == 0 || (b1 == b2 && f1 == f2));
    h_f:     assert ((t1 != 0 || f1) && (t2[22:16] >= 75 || f2) && (t1[22:16] >= 75 || f1) && (!f2 || f1));
    // the program against the sender: it is K ticks past a clock on which the line had been low for less than one tick
    h_lo:    assert (!busy || u2 > K || (u2 == K && r2 > e_sub));
    h_hi:    assert (!busy || u2 <= K || (u2 == K + 7'd1 && r2 <= e_sub));
    h_wait:  assert (p != 1 || u2 >= 75 || (u2 == 0 && r2 <= e_sub));
    h_idle:  assert (p > 1 || !f2 || u2 == 0 || t2 > {7'd75, 16'd0});
    h_first: assert (p != 0 || (e_divc == 0 && t2 == {7'd75, 16'd0} && t1 == t2));
    h_busy:  assert (!busy || f2);
    // what it has collected
    h_icnt:  assert (e_icnt == {2'd0, n});
    for (k = 0; k < 8; k = k + 1) assert (e_isr[24 + k] == (k + n >= 8 && b2[(k + n - 8) & 7]));
    h_isr:   assert (e_isr[23:0] == 0);
    h_rcnt:  assert (rcnt == rxc + {2'b0, busy && t2 > {7'd75, 16'd0}});
    h_rnew:  assert (!(busy && t2 > {7'd75, 16'd0}) || rq[rxc] == b2);
    for (k = 0; k < 4; k = k + 1) if (k < rxc) assert (rxw(rx_rp + k[1:0]) == {rq[k], 24'd0});
  end
`endif
endmodule
