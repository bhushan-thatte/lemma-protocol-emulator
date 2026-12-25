// UART 8N1 transmitter: the specification, written against the pins only, plus the glue that lets
// the solver relate it to the engine. Everything in part 1 is the claim. Everything in part 2 is a
// hint: it is proved too, so a wrong hint can only make the proof fail.
`default_nettype none
module proof (
    input wire clk, input wire push, input wire [31:0] data, input wire [12:0] pads);
`ifdef FAST
  wire [15:0] div = 16'd1;
`else
  (* anyconst *) reg [15:0] div;                    // every divider at once
`endif
  wire [15:0] D = div == 0 ? 16'd1 : div;
  wire [14:0] out; wire [7:0] oe; wire [2:0] txc;
  lemma_core #(.N(1)) core (.clk(clk), .rst_n(1'b1), .pads_in(pads), .pads_out(out), .pads_oe(oe),
    .imem_we(1'b0), .imem_addr(6'd0), .imem_data(20'd0), .cfg_we(1'b0), .cfg_addr(3'd0), .cfg_data(32'd0),
    .pin_we(1'b0), .ctrl_we(1'b0), .host_irq_set(8'd0), .host_irq_clr(8'd0), .tx_push(push), .rx_pop(1'b0),
    .tx_data(data), .rx_head(), .tx_count(txc), .rx_count(), .irq(), .en(), .stalled());
  wire pin = out[0];

  // ================= 1. SPECIFICATION =================
  // Bytes the chip accepted but has not started to send, oldest first.
  reg [7:0] q [0:4]; reg [2:0] cnt = 0;
  wire accept = push & (txc < 4);
  // Position inside the frame: bit slot t/8, clock `sub` of tick t.
  reg busy = 0; reg [6:0] t = 0; reg [15:0] sub = 0; reg [7:0] cur = 0;
  wire start = !busy & !pin;                        // a frame begins when the idle line falls
  wire active = busy | start;
  wire [6:0]  ct = start ? 7'd0 : t;
  wire [15:0] cs = start ? 16'd0 : sub;
  wire [7:0]  cb = start ? q[0] : cur;
  wire [3:0]  slot = ct[6:3];
  wire want = slot == 0 ? 1'b0 : slot == 9 ? 1'b1 : cb[slot - 4'd1];
  reg [19:0] w = 0;                                 // clocks a byte has waited with the line idle
  wire [2:0] left = cnt - {2'b0, start};
  integer i;
  always @(posedge clk) begin
    if (active) begin
      cur <= cb;
      if (cs == D - 16'd1) begin sub <= 0; busy <= ct != 7'd79; t <= ct == 7'd79 ? 7'd0 : ct + 7'd1; end
      else begin sub <= cs + 16'd1; busy <= 1; t <= ct; end
    end
    cnt <= left + {2'b0, accept};
    for (i = 0; i < 4; i = i + 1) if (start) q[i] <= q[i+1];
    if (accept) q[left] <= data[7:0];
    w <= (!active && cnt != 0) ? w + 20'd1 : 20'd0;
  end
  always @* begin
    s_driven: assert (oe[0]);                       // the pin is always driven
    s_nospur: assert (!start || cnt != 0);          // no frame without a byte
    s_wave:   assert (!active || pin == want);      // every clock of every frame is right
    s_prompt: assert (w <= {4'd0, D} * 9);          // an idle line starts within 9 ticks
  end

`ifdef FAST
  // Covers and counterexamples only, never the proof: one tick per clock, two bytes pushed back to back.
  reg [7:0] now = 0; reg [1:0] frames = 0; reg [7:0] c0 = 0;
  always @* assume (push == (now < 2) && data == (now == 0 ? 32'hA5 : 32'h3C));
  always @(posedge clk) begin
    now <= now + 8'd1;
    if (active && ct == 79) begin frames <= frames + 2'd1; if (frames == 0) c0 <= cur; end
  end
  always @* c_frame: cover (frames == 1 && c0 == 8'hA5 && start && q[0] == 8'h3C);   // one frame done, the next begins
`endif
  // ================= 2. HINTS (generated relation in rel.vh) =================
  wire [5:0] e_pc, e_seq, e_wt, e_wb; wire [4:0] e_delay; wire [31:0] e_x, e_osr; wire [5:0] e_ocnt; wire [15:0] e_divc; wire [19:0] e_ir;
  wire e_bub, e_en; wire [1:0] f_rp, f_wp; wire [31:0] m0, m1, m2, m3; wire [15:0] e_div;
  always @* assume (e_div == div);                  // the engine's divider register holds that constant
  wire [6:0] mon = active ? ct : 7'd80;             // 80 = line idle
  `include "rel.vh"
  wire [2:0] pend = {2'b0, e_pc == 6'd1};           // a byte sits in OSR, not started yet
  wire [7:0] inosr = (e_pc == 6'd1 || start) ? q[0] : cur;
  function [7:0] fifo(input [1:0] i); fifo = i == 0 ? m0[7:0] : i == 1 ? m1[7:0] : i == 2 ? m2[7:0] : m3[7:0]; endfunction
  integer k;
`ifndef SPEC_ONLY
  always @* begin
    h_rel:  assert (rel);
    h_t:    assert (t < 7'd80);
    h_seq:  assert (e_seq == (e_pc == e_wt ? e_wb : e_pc + 6'd1));
    h_en:   assert (e_en && !e_bub);
    h_div:  assert (e_divc < D);
    h_sub:  assert (!busy || start || sub == D - 16'd1 - e_divc);
    h_cnt:  assert (cnt == txc + pend + {2'b0, start} && txc <= 4 && cnt <= 5);
    h_ptr:  assert (f_wp == f_rp + txc[1:0]);
    h_start: assert (!start || (e_divc == D - 16'd1));
    for (k = 0; k < 4; k = k + 1)
      if (k < txc) assert (fifo(f_rp + k[1:0]) == q[k + pend + start]);
    for (k = 0; k < 8; k = k + 1)
      if ((e_pc == 6'd1 || (active && ct < 7'd72)) && k + e_ocnt < 8) assert (e_osr[k] == inosr[k + e_ocnt]);
    h_w0: assert (!(e_pc == 0 && cnt != 0 && !active) || w + {4'd0, e_divc} < {4'd0, D});
    h_w1: assert (!(e_pc == 1 && !active) || w <= (20'd8 - e_delay) * D + (D - 16'd1 - e_divc));
  end
`endif
endmodule
