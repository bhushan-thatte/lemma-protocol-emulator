// I2C master, open drain, repeated START, ACK read-back, clock stretching: the specification against the wires, then hints.
// The other devices on the bus are free inputs: any acknowledge, any read data, any amount of clock stretching.
// Part 1 is the claim. Part 2 is proved too, so a wrong hint can only make the proof fail.
// prove: split
// prove: cover-depth=330
// prove: idle-pads=3
// prove: q-bits=11
`default_nettype none
`include "age.vh"
module proof (
    input wire clk, input wire push, pop, input wire [31:0] data, input wire [10:0] others, input wire dsda, dscl);
  wire [12:0] pads;
  `include "glue.vh"
  // The wires. A chip can only pull a line low; it reads high when nobody pulls.
  wire msda = !(oe[0] & !out[0]), mscl = !(oe[1] & !out[1]);     // 1 = this chip lets go of the line
  wire sda = msda & dsda, scl = mscl & dscl;
  assign pads = {others, scl, sda};

  // ================= 1. SPECIFICATION =================
  // Words accepted and not finished, oldest first: {START first, STOP after, 8 data bits, ACK slot}
  (* mem2reg *) reg [10:0] q [0:5]; reg [2:0] cnt = 0;
  reg [3:0] nb = 0;                                 // bits of q[0] already on the bus (0 to 9)
  reg sd = 0, st = 0;                               // q[0]'s START is done; a START happened in this SCL high period
  reg lst = 1;                                      // the last accepted word ends with STOP, or nothing was accepted yet
  reg pmsda = 1, pmscl = 1, pdsda = 1; reg [1:0] hscl = 3, hsda = 3;     // the previous clocks
  wire rel = mscl & !pmscl, fall = !mscl & pmscl;
  wire start = mscl & pmsda & !msda, stop = mscl & !pmsda & msda;         // SDA moving while SCL is let go
  wire bitend = fall & !st;                         // every other SCL pulse carries a bit
  wire done = (bitend & nb == 4'd8 & !q[0][9]) | stop;
  wire [2:0] left = cnt - {2'b0, done};
  wire expect = cnt != 0 && nb < 9 && (sd || !q[0][10]);                  // a data bit is due
  // Receive: a bit is what the SDA wire shows when the SCL wire rises
  wire take = scl & !hscl[0] & expect;
  reg [3:0] rn = 0; reg [8:0] rb = 0; (* mem2reg *) reg [8:0] rq [0:4]; reg [2:0] rcnt = 0;
  wire word = take & (rn == 4'd8);
  wire got = pop & (rxc != 0);
  // Stopwatches
  wire [5:0] cu, clu, du, dlu, hu, hlu, wu, wlu; wire [15:0] cr, clr, dr, dlr, hr, hlr, wr, wlr;
  age #(63) t_scl  (clk, mscl != pmscl, D, cu, cr, clu, clr);             // since this chip last moved SCL
  age #(63) t_sda  (clk, msda != pmsda, D, du, dr, dlu, dlr);             // since this chip last moved SDA
  age #(63) t_high (clk, !scl | !hscl[0], D, hu, hr, hlu, hlr);           // since the SCL wire went high
  age #(0)  t_wait (clk, cnt == 0 || mscl != pmscl || msda != pmsda || (mscl & !scl), D, wu, wr, wlu, wlr);   // no progress
  integer i;
  always @(posedge clk) begin
    pmsda <= msda; pmscl <= mscl; pdsda <= dsda; hscl <= {hscl[0], scl}; hsda <= {hsda[0], sda};
    st <= start | (st & !fall);
    sd <= !done & (sd | start);
    nb <= done ? 4'd0 : nb + {3'd0, bitend};
    cnt <= left + {2'b0, accept};
    for (i = 0; i < 5; i = i + 1) if (done) q[i] <= q[i+1];
    if (accept) begin q[left] <= data[31:21]; lst <= data[30]; end
    if (take) begin rn <= word ? 4'd0 : rn + 4'd1; rb <= {rb[7:0], sda}; end
    for (i = 0; i < 4; i = i + 1) if (got) rq[i] <= rq[i+1];
    if (word) rq[rcnt - {2'b0, got}] <= {rb[7:0], sda};
    rcnt <= rcnt + {2'b0, word} - {2'b0, got};
  end
  always @* begin
    // What the proof relies on: the I2C rules for the other devices, and two rules for the host.
    assume (!(hscl[0] && mscl) || dscl);            // a device may hold SCL low, but not pull it down while it is high
    assume (!(hscl[0] && scl) || dsda == pdsda);    // a device moves SDA only while SCL is low
    assume (!accept || !lst || data[31]);           // the first word, and any word after a STOP, begins with START
    assume (rxc < 4);                               // the host empties the RX FIFO before it fills
    // Wires
    s_od:     assert ((out[1:0] & oe[1:0]) == 0 && oe[7:2] == 0);         // never drives a line high
    s_one:    assert (msda == pmsda || mscl == pmscl);                    // never moves both lines at once
    // Order: the bus carries exactly the accepted words, and nothing else
    s_start:  assert (!start || (cnt != 0 && q[0][10] && !sd && nb == 0));
    s_stop:   assert (!stop || (cnt != 0 && q[0][9] && nb == 9));
    s_bit:    assert (!bitend || (expect && pmsda == q[0][4'd8 - nb]));   // the right bit, MSB first, for the whole high time
    s_nospur: assert (!rel || cnt != 0);
    // Timing, in ticks
    s_low:    assert (!rel || clu >= 10);           // SCL low time
    s_high:   assert (!fall || hlu >= 7);           // SCL high time, counted on the wire, so stretching never shortens it
    s_setup:  assert (!rel || dlu >= 6);            // SDA steady before SCL rises
    s_hold:   assert (msda == pmsda || mscl || clu >= 3);                 // and after SCL falls
    s_susta:  assert (!(start | stop) || hlu >= 8); // SCL high before START, repeated START or STOP
    s_hdsta:  assert (!(fall & st) || dlu >= 8);    // SDA low before SCL falls in a START
    s_buf:    assert (!start || dlu >= 20);         // bus free between STOP and START
    s_prompt: assert (wu < 33);                     // never hangs: 33 ticks without progress only if a device holds SCL
    // Receive
    s_rxn:    assert (rcnt == rxc || (rcnt == rxc + 3'd1 && mscl));       // one word per nine bits, before SCL falls again
    s_rxd:    assert (rxc == 0 || rx_head == {23'd0, rq[0]});             // holding exactly the bits on the wire
  end
`ifdef SPEC_ONLY
  localparam [31:0] W0 = 32'hA9600000;              // no STOP, so the second word opens with a repeated START
`else
  localparam [31:0] W0 = 32'hE9600000;
`endif
`ifdef FAST
  // One concrete bus for covers and counterexamples: a device that answers with its own bits and stretches SCL.
  reg [9:0] now = 0; reg hold = 0; reg bits = 1;
  always @* assume (push == (now < 2) && data == (now == 0 ? W0 : 32'hCFA00000) && !pop && dscl == !hold && dsda == bits && others == 0);
  always @(posedge clk) begin
    now <= now + 10'd1; hold <= (now < 120 || (now > 124 && now < 150)) && (hold || (now > 80 && !mscl));   // two bits in a row
    if (!mscl && !pmscl && cu == 1) bits <= now[4] | now[1];
  end
  always @* c_txn: cover (stop && rcnt == 1 && now > 120 && !rb[4]);
`endif

`ifndef SPEC_ONLY
  // ================= 2. HINTS =================
  wire [5:0] p = e_pc + 6'd0, d = e_delay + 6'd0;    // (a plain alias would be cut loose when prove.py connects e_pc)
  wire serve = p != 0 && !(p == 15 && e_y == 0);    // the program holds a word that is not finished
  wire fresh = p <= 5;                              // SCL is as the last word left it: low mid-transfer, let go after STOP
  wire inbit = p >= 10 && p <= 14;
  wire [3:0] nb1 = done ? 4'd0 : nb + {3'd0, bitend};
  wire sd1 = !done & (sd | start), st1 = start | (st & !fall);
  wire late = (p == 12 || p == 13) && hscl[0];      // the bit is on the wire but not yet in ISR
  function [10:0] at(input [2:0] k); at = q[k + {2'b0, done}]; endfunction
  function stops(input [2:0] k); stops = q[k + {2'b0, done}][9]; endfunction
  function starts(input [2:0] k); starts = q[k + {2'b0, done}][10]; endfunction
  wire [10:0] w0 = at(0);
  function ge(input [5:0] u, input [15:0] r, input [5:0] j); ge = u > j || (u == j && r >= e_sub); endfunction
  function le(input [5:0] u, input [15:0] r, input [5:0] j); le = u < j || (u == j && r <= e_sub); endfunction
  wire [5:0] wmax = p == 0 ? 6'd8 - d : p <= 4 ? 6'd8 + p : p == 5 ? 6'd20 - d : p == 6 ? 6'd24 - d : p == 7 ? 6'd32 - d :
    p == 8 ? 6'd7 - d : p == 9 ? 6'd12 - d : p == 10 ? 6'd13 - d : p == 11 ? 6'd20 - d : p == 12 ? 6'd3 : p == 13 ? 6'd7 - d :
    p == 14 ? 6'd10 - d : p == 15 ? 6'd2 - d : p == 16 ? 6'd3 : p == 17 ? 6'd11 - d : p == 18 ? 6'd3 : 6'd11 - d;
  wire [5:0] dmax = p == 0 || p == 5 || p == 7 || p == 8 || p == 17 || p == 19 ? 6'd7 : p == 11 ? 6'd6 :
    p == 6 || p == 9 || p == 13 ? 6'd3 : p == 10 || p == 14 || p == 15 ? 6'd2 : 6'd0;
  wire [3:0] used = p == 0 ? 4'd0 : p <= 3 ? p[3:0] - 4'd1 : p <= 9 ? 4'd2 : p == 10 ? 4'd2 + nb1 : 4'd3 + nb1;   // bits gone from OSR
  reg [19:0] want;
  always @* case (p)
    0: want = e_ir0;   1: want = e_ir1;   2: want = e_ir2;   3: want = e_ir3;   4: want = e_ir4;   5: want = e_ir5;   6: want = e_ir6;
    7: want = e_ir7;   8: want = e_ir8;   9: want = e_ir9;  10: want = e_ir10; 11: want = e_ir11; 12: want = e_ir12; 13: want = e_ir13;
    14: want = e_ir14; 15: want = e_ir15; 16: want = e_ir16; 17: want = e_ir17; 18: want = e_ir18; default: want = e_ir19;
  endcase
  integer k;
  always @* begin
    h_pc:    assert (p <= 19 && d <= dmax);
    h_ir:    assert (e_ir == want);
    h_drv:   assert (oe[7:2] == 0 && e_oe == 8'd3);
    h_scl:   assert (fresh || mscl == (p == 6 || p == 7 || p == 8 || p == 12 || p == 13 || p == 14 || p >= 18));
    h_d0:    assert (!(p == 0 && d != 0) || mscl);
    h_free:  assert (!(fresh && mscl) || msda);     // after STOP both lines are free
    h_sda1:  assert (!(p >= 5 && p <= 7) || msda);
    h_sda0:  assert (!(p == 8 || p >= 17) || !msda);
    h_st:    assert (st1 == (p == 8));
    h_y:     assert (!(serve && p >= 3) || e_y == {31'd0, w0[9]});
    h_y15:   assert (p != 15 || e_y <= 1);
    h_y16:   assert (p < 16 || w0[9]);
    h_x3:    assert (!(p == 2 || p == 3) || e_x == {31'd0, w0[10]});
    h_x4:    assert (!(p >= 4 && p <= 8) || w0[10]);
    h_xb:    assert (!inbit || (nb1 <= 8 && e_x == 32'd8 - {28'd0, nb1}));
    h_nb:    assert (inbit || nb1 == (serve && p >= 15 ? 4'd9 : 4'd0));
    h_sd:    assert (sd1 == (serve && w0[10] && p >= 8));
    h_left:  assert (left == txc + {2'b0, serve});
    h_bit:   assert (!(p >= 11 && p <= 14) || msda == w0[4'd8 - nb1]);
    h_ocnt:  assert (!(p >= 1 && p <= 14) || e_ocnt == {2'd0, used});
    for (k = 0; k < 11; k = k + 1) if (p >= 1 && p <= 14 && k + used < 11) assert (e_osr[31 - k] == w0[4'd10 - k[3:0] - used]);
    for (k = 0; k < 4; k = k + 1) if (k < txc) assert (txw(tx_rp + k[1:0]) >> 21 == {21'd0, at(k[2:0] + {2'b0, serve})});
    for (k = 0; k < 4; k = k + 1) if (k + 1 < left) assert (!stops(k[2:0]) || starts(k[2:0] + 3'd1));
    h_lst:   assert (left != 0 || lst == mscl);
    for (k = 0; k < 5; k = k + 1) if (k + 1 == left) assert (lst == stops(k[2:0]));
    h_first: assert (!(p <= 3 && mscl && left != 0) || w0[10]);
    // the wires as the synchronizer saw them
    h_sy:    assert (e_sync0[1:0] == {hscl[0], hsda[0]} && e_sync1[1:0] == {hscl[1], hsda[1]});
    h_psda:  assert (hsda[0] == (pmsda & pdsda));
    h_calm:  assert (!(p == 6 || p == 7 || (p >= 12 && p <= 14) || p >= 18) || msda == pmsda);   // SDA rests while SCL is high
    h_seen:  assert (!((p == 6 || p == 12 || p == 18) && hscl[1]) || (hscl[0] && scl));
    h_old:   assert (!(p == 5 || p == 11 || p == 17) || mscl || hscl == 0);
    h_old1:  assert (mscl || !hscl[0] || (cu == 0 && cr == 0));
    h_old2:  assert (mscl || !hscl[1] || cu == 0 || (cu == 1 && cr == 0));
    h_old3:  assert (mscl || !hscl[1] || D == 1 || cr <= 1);
    h_up:    assert (!(p == 7 || p == 8 || p == 13 || p == 14 || p == 19) || (scl && hscl == 3));
    // stopwatches
    h_c15:   assert (p != 15 || ge(cu, cr, 6'd2 - d));
    h_c0:    assert (!(fresh && p <= 4 && !mscl) || ge(cu, cr, 6'd3 + p));
    h_c5:    assert (!(p == 5 && !mscl) || ge(cu, cr, 6'd15 - d));
    h_c9:    assert (p != 9 || ge(cu, cr, 6'd3 - d));
    h_c10:   assert (p != 10 || ge(cu, cr, 6'd2 - d));
    h_c11:   assert (p != 11 || ge(cu, cr, 6'd9 - d));
    h_c16:   assert (p != 16 || ge(cu, cr, 6'd3));
    h_c17:   assert (p != 17 || ge(cu, cr, 6'd11 - d));
    h_d5:    assert (!(p == 5 || p == 8 || p == 17) || ge(du, dr, 6'd7 - d));
    h_d6:    assert (p != 6 || ge(du, dr, 6'd11 - d));
    h_d7:    assert (p != 7 || ge(du, dr, 6'd19 - d));
    h_d11:   assert (p != 11 || ge(du, dr, 6'd6 - d));
    h_h7:    assert (!(p == 7 || p == 19) || ge(hu, hr, 6'd7 - d));
    h_h8:    assert (p != 8 || ge(hu, hr, 6'd15 - d));
    h_h13:   assert (p != 13 || ge(hu, hr, 6'd3 - d));
    h_h14:   assert (p != 14 || ge(hu, hr, 6'd6 - d));
    h_w:     assert (le(wu, wr, wmax));
    h_w0:    assert (cnt != 0 || (wu == 0 && wr == 0));
    h_w1:    assert (!mscl || hscl[0] || wu == 0 || (wu == 1 && wr == 0));
    h_w1r:   assert (!mscl || hscl[0] || wr <= 1);
    h_w2:    assert (!mscl || hscl[1] || wu < 2 || (wu == 2 && wr == 0));
    h_w2r:   assert (!mscl || hscl[1] || wu * 2 + wr <= 4);
    // receive
    h_rn:    assert (rn == (p == 10 || p == 11 ? nb1 : p >= 12 && p <= 14 ? ((p == 14 || hscl[0]) ? (nb1 == 8 ? 4'd0 : nb1 + 4'd1) : nb1) : 4'd0));
    h_icnt:  assert (e_icnt == {2'd0, p >= 10 && p <= 13 ? nb1 : p == 14 && nb1 != 8 ? nb1 + 4'd1 : 4'd0});
    for (k = 0; k < 8; k = k + 1) assert (e_isr[k] == (k < e_icnt && rb[late ? k + 1 : k]));
    h_isr:   assert (e_isr[31:8] == 0);
    h_now:   assert (!(late && hscl[1]) || hsda[1] == rb[0]);
    h_now0:  assert (!late || hsda[0] == rb[0]);
    h_rcnt:  assert (rcnt == rxc + {2'b0, late && nb1 == 8});
    h_rlast: assert (!(late && nb1 == 8) || rq[rxc] == rb);
    for (k = 0; k < 4; k = k + 1) if (k < rxc) assert (rxw(rx_rp + k[1:0]) == {23'd0, rq[k]});
  end
`endif
endmodule
