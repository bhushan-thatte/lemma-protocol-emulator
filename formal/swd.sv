// SWD host: runs of 1 to 128 bits, driven or listening, on one data line that changes direction. Specification, then hints.
// Part 1 is the claim. Part 2 is proved too, so a wrong hint can only make the proof fail.
// prove: split
// prove: cover-depth=80
// prove: q-bits=32
`default_nettype none
`include "age.vh"
module proof (
    input wire clk, input wire push, pop, input wire [31:0] data, input wire [12:0] pads);
  `include "glue.vh"
  wire dio = out[0], drv = oe[0], sck = out[1];     // pads[0] is the SWDIO wire: any value, on any clock

  // ================= 1. SPECIFICATION =================
  // Runs accepted and not finished, oldest first: {24 bits to send, LSB first; bits left - 1; drive the line}.
  // Each rising clock edge uses up one bit of q[0].
  (* mem2reg *) reg [31:0] q [0:5]; reg [2:0] cnt = 0;
  reg psck = 0, pdio = 0, pdrv = 0;
  wire rise = sck & !psck, fall = !sck & psck;
  wire done = rise & (q[0][7:1] == 0);              // the last bit of a run
  wire [2:0] left = cnt - {2'b0, done};
  // Reply: the wire as it was 3 clocks before each rising edge (the synchronizer's delay; div >= 2 keeps that inside the bit), newest bit on top
  reg last = 0;                                     // the last bit is out, its clock still high
  reg [2:0] was = 0; reg [31:0] rb = 0;
  (* mem2reg *) reg [31:0] rq [0:3]; reg [2:0] rcnt = 0;
  wire word = fall & last;
  wire got = pop & (rxc != 0);
  // Stopwatches
  wire [5:0] cu, clu, du, dlu, ou, olu, wu, wlu; wire [15:0] cr, clr, dr, dlr, or_, olr, wr, wlr;
  age #(63) t_sck  (clk, sck != psck, D, cu, cr, clu, clr);
  age #(63) t_dio  (clk, dio != pdio, D, du, dr, dlu, dlr);
  age #(63) t_drv  (clk, drv != pdrv, D, ou, or_, olu, olr);
  age #(0)  t_wait (clk, cnt == 0 || sck, D, wu, wr, wlu, wlr);           // work pending, clock low
  integer i;
  always @(posedge clk) begin
    psck <= sck; pdio <= dio; pdrv <= drv; was <= {was[1:0], pads[0]};
    last <= done | (last & !fall);
    cnt <= left + {2'b0, accept};
    if (rise) q[0] <= {1'b0, q[0][31:9], q[0][7:1] - 7'd1, q[0][0]};
    for (i = 0; i < 5; i = i + 1) if (done) q[i] <= q[i+1];
    if (accept) q[left] <= data;
    if (rise) rb <= {was[2], rb[31:1]};
    if (word) rb <= 0;
    for (i = 0; i < 3; i = i + 1) if (got) rq[i] <= rq[i+1];
    if (word && !(got && rcnt == 0)) rq[rcnt - {2'b0, got}] <= rb;
    rcnt <= rcnt + {2'b0, word} - {2'b0, got};
  end
  always @* begin
    assume (rxc < 4);                               // the host empties the RX FIFO before it fills
    s_clk:    assert (oe[1] && oe[7:2] == 0);       // the clock is always driven, other pins never
    s_nospur: assert (!rise || cnt != 0);           // exactly as many clocks as the runs ask for
    s_dir:    assert (!rise || drv == q[0][0]);     // the line is driven in driving runs and let go in listening ones
    s_bit:    assert (!rise || !drv || dio == q[0][8]);                   // with the right bit, LSB first
    s_setup:  assert (!rise || dlu >= 2);           // the bit is steady two ticks before the edge
    s_turn:   assert (!rise || olu >= 4);           // a change of direction, four ticks
    s_hold:   assert (!(sck && psck) || (dio == pdio && drv == pdrv));    // neither moves while the clock is high
    s_low:    assert (!rise || clu >= 2);           // clock low at least two ticks
    s_high:   assert (!fall || (clu == 2 && clr == 0));                   // clock high exactly two
    s_high2:  assert (!sck || cu < 2);
    s_prompt: assert (wu < 7);                      // accepted work moves within seven ticks
    s_rxn:    assert (rxc == rcnt + {2'b0, word});  // one reply per run, as its last clock falls
    s_rxd:    assert (rxc == 0 || rx_head == (rcnt == 0 ? rb : rq[0]));   // holding the last 32 bits seen on the wire
  end
`ifdef FAST
  reg [7:0] now = 0; reg tgt = 0;                   // drive 8 bits, then listen to 4 that change after each rising edge
  always @* assume (push == (now < 2) && data == (now == 0 ? 32'h0000A50F : 32'h00000006) && pop == (now == 90) && pads == {12'd0, drv ? dio : tgt});
  always @(posedge clk) begin now <= now + 8'd1; if (rise) tgt <= !tgt; end
  // At one clock per tick the sample point falls in the previous bit, so 0xA5 comes back one bit late, as 0x4A.
  always @* c_runs: cover (rcnt == 2 && rq[0] == 32'h4A000000 && rq[1][31:28] != 0 && rq[1][31:28] != 15);
`endif

`ifndef SPEC_ONLY
  // ================= 2. HINTS =================
  wire [5:0] p = e_pc + 6'd0, d = e_delay + 6'd0;   // (a plain alias would be cut loose when prove.py connects e_pc)
  wire last1 = done | (last & !fall);
  wire serve = p != 0 && !last1;                    // the program holds a run that is not finished
  wire [31:0] w0 = done ? q[1] : rise ? {1'b0, q[0][31:9], q[0][7:1] - 7'd1, q[0][0]} : q[0];      // the oldest run, after this edge
  wire [31:0] rb1 = word ? 32'd0 : rise ? {was[2], rb[31:1]} : rb;
  function [31:0] at(input [2:0] k); at = q[k + {2'b0, done}]; endfunction
  function ge(input [5:0] u, input [15:0] r, input [5:0] j); ge = u > j || (u == j && r >= e_sub); endfunction
  function le(input [5:0] u, input [15:0] r, input [5:0] j); le = u < j || (u == j && r <= e_sub); endfunction
  integer k;
  always @* begin
    h_pc:    assert (p <= 6 && d <= (p == 4 ? 1 : 0));
    h_ir:    assert (e_ir == (p == 0 ? e_ir0 : p == 1 ? e_ir1 : p == 2 ? e_ir2 : p == 3 ? e_ir3 : p == 4 ? e_ir4 : p == 5 ? e_ir5 : e_ir6));
    h_sck:   assert (p == 3 || sck == (p >= 5));
    h_last:  assert (last1 == (p == 6 || (p == 5 && e_x == 0)));
    h_left:  assert (left == txc + {2'b0, serve});
    h_drv:   assert (!(serve && p >= 2) || drv == w0[0]);
    h_o1:    assert (p != 1 || e_osr == w0);
    h_o2:    assert (p != 2 || e_osr == w0 >> 1);
    h_o3:    assert (!(serve && (p == 3 || p == 5)) || e_osr == w0 >> 8);
    h_o4:    assert (p != 4 || e_osr == w0 >> 9);
    h_dio:   assert (p != 4 || dio == w0[8]);
    h_x:     assert (!(p == 3 || p == 4) || e_x == {25'd0, w0[7:1]});
    h_x5:    assert (!(p == 5 && serve) || e_x == {25'd0, w0[7:1]} + 32'd1);
    for (k = 0; k < 4; k = k + 1) if (k < txc) assert (txw(tx_rp + k[1:0]) == (k == 0 && !serve ? w0 : at(k[2:0] + {2'b0, serve})));
    // stopwatches
    h_c4:    assert (p != 4 || ge(cu, cr, 6'd1 - d));
    h_c5:    assert (p != 5 || (cu == 0 && cr == e_sub));
    h_c6:    assert (!(p == 6 || (p == 3 && sck)) || (cu == 1 && cr == e_sub));
    h_d4:    assert (p != 4 || ge(du, dr, 6'd1 - d));
    h_t1:    assert (p != 2 || ge(ou, or_, 6'd0));
    h_t2:    assert (!(p == 3 && !sck) || ge(ou, or_, 6'd1));
    h_t4:    assert (p != 4 || ge(ou, or_, 6'd3 - d));
    h_t5:    assert (!(p == 5 || (p == 3 && sck)) || ge(ou, or_, 6'd4));
    h_w:     assert (sck || le(wu, wr, p <= 3 ? p + 6'd1 : 6'd6 - d));
    h_w0:    assert (!(sck || cnt == 0) || (wu == 0 && wr == 0));
    // reply
    h_sy:    assert (e_sync0[0] == was[0] && e_sync1[0] == was[1]);
    h_isr:   assert (e_isr == (p == 1 || p == 2 || p == 0 ? 32'd0 : rb1));
    h_rb0:   assert (p > 2 || rb1 == 0);
    for (k = 0; k < 4; k = k + 1) if (k < rcnt) assert (rxw(rx_rp + k[1:0]) == rq[k]);
    h_rnew:  assert (!word || rxw(rx_rp + rcnt[1:0]) == rb);
  end
`endif
endmodule
