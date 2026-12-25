// SPI mode 0 master, full duplex: the specification against the pins, then hints.
// Part 1 is the claim. Part 2 is proved too, so a wrong hint can only make the proof fail.
// prove: split
// prove: cover-depth=45
`default_nettype none
module proof (
    input wire clk, input wire push, pop, input wire [31:0] data, input wire [12:0] pads);
  `include "glue.vh"
  wire mosi = out[0], sck = out[1], miso = pads[2];
  wire [17:0] D2 = {1'b0, D, 1'b0};                 // two ticks

  // ================= 1. SPECIFICATION =================
  // Transmit: bytes accepted and not fully sent, oldest first; b = bits of q[0] already clocked out.
  reg [7:0] q [0:5]; reg [2:0] cnt = 0; reg [2:0] b = 0;
  reg psck = 0, pmosi = 0;
  reg [17:0] level = 0;                             // clocks SCK has held its level, up to the previous clock (stops at 2D)
  reg [17:0] still = 0;                             // the same for MOSI
  wire rise = sck & !psck, fall = !sck & psck;
  wire done = rise & (b == 3'd7);                   // last bit of a byte
  wire [2:0] cb = b + {2'b0, rise};
  wire [2:0] left = cnt - {2'b0, done};
  reg [18:0] w = 0;                                 // clocks with work pending and SCK low
  // Receive: MISO two clocks ago is what the synchronizer shows now. The bit is taken on the last clock of the
  // first high tick, so on the pad it is the value D-3 clocks after the rise (before it for D < 3).
  reg [1:0] mh = 0; reg [2:0] rn = 0; reg [7:0] rb = 0; reg [7:0] rq [0:3]; reg [2:0] rcnt = 0;
  wire [17:0] high = rise ? 18'd1 : level + 18'd1;  // clocks high including this one
  wire take = sck & (high == {2'b0, D});
  wire word = take & (rn == 3'd7);
  wire got = pop & (rcnt != 0);
  integer i;
  always @(posedge clk) begin
    psck <= sck; pmosi <= mosi; mh <= {mh[0], miso};
    level <= sck != psck ? 18'd1 : level == D2 ? level : level + 18'd1;
    still <= mosi != pmosi ? 18'd1 : still == D2 ? still : still + 18'd1;
    b <= cb;
    cnt <= left + {2'b0, accept};
    for (i = 0; i < 5; i = i + 1) if (done) q[i] <= q[i+1];
    if (accept) q[left] <= data[31:24];
    w <= (!sck && cnt != 0) ? w + 19'd1 : 19'd0;
    if (take) begin rn <= rn + 3'd1; rb <= {rb[6:0], mh[1]}; end
    for (i = 0; i < 3; i = i + 1) if (got) rq[i] <= rq[i+1];
    if (word) begin rq[rcnt - {2'b0, got}] <= {rb[6:0], mh[1]}; rb <= 0; end
    rcnt <= rcnt + {2'b0, word} - {2'b0, got};
  end
  always @* begin
    assume (rxc < 4);                               // the host empties the RX FIFO before it fills
    s_driven: assert (oe[1:0] == 2'b11 && !oe[2]);
    s_nospur: assert (!rise || cnt != 0);           // no clock pulse without data
    s_mosi:   assert (!rise || mosi == q[0][3'd7 - b]);   // right bit, MSB first
    s_setup:  assert (!rise || (still == D2 && mosi == pmosi));   // MOSI steady two full ticks before the edge
    s_hold:   assert (!(sck && psck) || mosi == pmosi);   // and as long as SCK is high
    s_low:    assert (!rise || level == D2);        // SCK low at least two ticks
    s_high:   assert (!fall || level == D2);        // SCK high two ticks
    s_high2:  assert (!(sck && psck) || level < D2);      // and never longer
    s_prompt: assert (w <= {1'b0, D, 2'b0});        // pending data moves within four ticks
    s_rxn:    assert (rxc == rcnt);                 // one RX word per eight clocks, no more, no less
    s_rxd:    assert (rcnt == 0 || rx_head == {24'd0, rq[0]});    // holding exactly the bits seen on MISO
  end
`ifdef FAST
  reg [7:0] now = 0; reg [7:0] echo = 0;
  always @* assume (push == (now < 2) && data == (now == 0 ? 32'hA5000000 : 32'h3C000000) && pop == (now == 50));
  always @(posedge clk) begin now <= now + 8'd1; end
  always @* c_byte: cover (rcnt == 1 && rq[0] == 8'h96 && rise && b == 0 && q[0] == 8'h3C);
`endif

`ifndef SPEC_ONLY
  // ================= 2. HINTS =================
  wire s0 = e_pc == 0 && e_delay == 0;              // about to shift out the next bit, or waiting for data
  wire s1 = e_pc == 1 && e_delay == 1;              // SCK low, first tick
  wire s2 = e_pc == 1 && e_delay == 0;              // SCK low, second tick
  wire s3 = e_pc == 2 && e_delay == 0;              // SCK high, first tick
  wire pre = s1 | s2;                               // a bit is on MOSI, its clock edge still to come
  wire full = e_ocnt < 8;                           // OSR holds unsent bits
  wire [2:0] onpin = {2'b0, pre && !(e_ocnt >= 1 && e_ocnt < 8)};   // the byte on the pin has already left OSR
  wire [17:0] sub1 = {2'b0, e_sub} + 18'd1;
  wire [17:0] lnow = sck != psck ? 18'd1 : level == D2 ? level : level + 18'd1;   // including this clock
  wire [17:0] snow = mosi != pmosi ? 18'd1 : still == D2 ? still : still + 18'd1;
  function [7:0] at(input [2:0] k); at = q[k + {2'b0, done}]; endfunction          // queue after this clock's edge
  wire [7:0] osrb = onpin[0] ? q[1] : at(0);        // the byte OSR is shifting out
  integer k;
  always @* begin
    h_state: assert (s0 | s1 | s2 | s3);
    h_ir:    assert (e_ir == (s0 ? e_ir0 : pre ? e_ir1 : e_ir2));
    h_sck:   assert ((!pre || !sck) && (!s3 || sck));
    h_ocnt:  assert (e_ocnt <= 8 || (e_ocnt == 32 && s0 && !sck));
    h_cnt:   assert (left == txc + {2'b0, full} + onpin);
    h_b:     assert (cb == (pre ? e_ocnt[2:0] - 3'd1 : e_ocnt[2:0]));
    h_pin:   assert (!pre || mosi == q[0][3'd7 - b]);
    for (k = 0; k < 8; k = k + 1)
      if (k + e_ocnt < 8) assert (e_osr[31 - k] == osrb[3'd7 - k[2:0] - e_ocnt[2:0]]);
    for (k = 0; k < 4; k = k + 1)
      if (k < txc) assert (txw(tx_rp + k[1:0]) >> 24 == {24'd0, at(k[2:0] + {2'b0, full} + onpin)});
    h_l1: assert (!s1 || (lnow >= sub1 && snow >= sub1));
    h_l2: assert (!s2 || (lnow >= {2'b0, D} + sub1 && snow >= {2'b0, D} + sub1));
    h_l3: assert (!s3 || lnow == sub1);
    h_l0: assert (!(s0 && sck) || lnow == {2'b0, D} + sub1);
    h_lt: assert (level <= D2 && still <= D2);
    h_w0: assert (!(s0 && !sck && cnt != 0) || w + e_divc < (full ? D2 : {2'b0, D}));
    h_w1: assert (!s1 || w <= D2 + e_sub);
    h_w2: assert (!s2 || w <= D2 + D + e_sub);
    h_sy: assert (e_sync0[2] == mh[0] && e_sync1[2] == mh[1]);
    h_rn: assert (e_icnt == {3'd0, rn} && e_isr == {24'd0, rb});
    h_rb: assert ((rb >> rn) == 0);
    for (k = 0; k < 4; k = k + 1) if (k < rcnt) assert (rxw(rx_rp + k[1:0]) == {24'd0, rq[k]});
  end
`endif
endmodule
