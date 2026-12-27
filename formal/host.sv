// The host's SPI port, from its pins to the chip's internal bus: every command, any number of words, frames cut short anywhere.
// The rest of the chip is free: FIFO contents and levels, flags and engine states may change on any clock.
`default_nettype none
module host (
    input wire clk, sck, cs_n, mosi, input wire [63:0] rx_head, input wire [5:0] tx_count, rx_count, input wire [7:0] irq, input wire [1:0] en, stalled);
  reg up = 0; always @(posedge clk) up <= 1;        // reset on the first clock
  wire miso, imem_we, pin_we, ctrl_we; wire [1:0] cfg_we, tx_push, rx_pop; wire [2:0] widx; wire [31:0] word; wire [7:0] irq_set, irq_clr;
  lemma_host #(.N(2)) h (.clk(clk), .rst_n(up), .sck(sck), .cs_n(cs_n), .mosi(mosi), .miso(miso), .imem_we(imem_we), .cfg_we(cfg_we), .widx(widx), .word(word),
    .pin_we(pin_we), .ctrl_we(ctrl_we), .irq_set(irq_set), .irq_clr(irq_clr), .tx_push(tx_push), .rx_pop(rx_pop), .rx_head(rx_head), .tx_count(tx_count),
    .rx_count(rx_count), .irq(irq), .en(en), .stalled(stalled));
  // ---- read-only views, connected by hw.py
  wire [2:0] u_sck_s, v_sck_s; assign v_sck_s = u_sck_s + 3'd0;
  wire [1:0] u_cs_s, v_cs_s; assign v_cs_s = u_cs_s + 2'd0;
  wire [1:0] u_mosi_s, v_mosi_s; assign v_mosi_s = u_mosi_s + 2'd0;
  wire [1:0] u_phase, v_phase; assign v_phase = u_phase + 2'd0;
  wire [4:0] u_bits, v_bits; assign v_bits = u_bits + 5'd0;
  wire [7:0] u_cmd, v_cmd; assign v_cmd = u_cmd + 8'd0;
  wire [0:0] u_wr, v_wr; assign v_wr = u_wr + 1'd0;
  wire [0:0] u_rvalid, v_rvalid; assign v_rvalid = u_rvalid + 1'd0;
  wire [2:0] u_widx, v_widx; assign v_widx = u_widx + 3'd0;
  wire [1:0] u_tx_ovf, v_tx_ovf; assign v_tx_ovf = u_tx_ovf + 2'd0;
  wire [1:0] u_rx_unf, v_rx_unf; assign v_rx_unf = u_rx_unf + 2'd0;
  // ---- the pins as they were 2 and 3 clocks ago (the synchronizer); a bit is sent by each rising SCK edge while CS_n is low
  reg [2:0] sck_h; reg [1:0] cs_h, mosi_h;
  always @(posedge clk) if (!up) begin sck_h <= 7; cs_h <= 3; mosi_h <= 0; end else begin sck_h <= {sck_h[1:0], sck}; cs_h <= {cs_h[0], cs_n}; mosi_h <= {mosi_h[0], mosi}; end
  wire idle = cs_h[1], bit_ = sck_h[1] && !sck_h[2] && !idle, b = mosi_h[1];
  reg [1:0] gap = 0; always @(posedge clk) gap <= bit_ ? 2'd3 : gap == 0 ? 2'd0 : gap - 2'd1;
  // ---- where in the frame we are: 0-7 command, then for reads 8-15 dummy; words of 32 bits follow, at 8-39 or 16-47
  reg [5:0] pos; reg [7:0] c; reg [2:0] w; reg [31:0] sh, out; reg [5:0] seen; reg there;
  wire rd = c[7], data = pos >= (rd ? 16 : 8);
  wire endw = bit_ && !rd && pos == 39;             // last bit of a written word
  wire load = bit_ && pos >= 8 && rd && (pos == 15 || pos == 47);       // next word to read is chosen, as the last bit before it passes
  wire [2:0] nw = pos == 15 ? 3'd0 : w + 3'd1;
  reg e1, e2; reg [2:0] iw; reg [1:0] ovf, unf;     // a word was completed one clock ago, two clocks ago; its index; error flags
  reg [31:0] val; integer i; wire c4 = c[7:4] == 4;
  wire mine = c[3:0] < 2; wire [2:0] txn = c[0] ? tx_count[5:3] : tx_count[2:0], rxn = c[0] ? rx_count[5:3] : rx_count[2:0];
  always @* begin                                   // what each read command returns
    val = 0;
    if (c[7:4] == 8 && mine && rxn != 0) val = c[0] ? rx_head[63:32] : rx_head[31:0];
    if (c[7:4] == 9) val = nw[0] ? {17'd0, rx_count[5:3], 1'b0, tx_count[5:3], 1'b0, rx_count[2:0], 1'b0, tx_count[2:0]} : {irq, 8'd0, 2'd0, unf, 2'd0, ovf, 2'd0, stalled, 2'd0, en};
    if (c[7:4] == 10) val = {"LEM", 8'd2};
  end
  wire pop = bit_ && pos == 46 && c[7:4] == 8 && there;      // one bit before the end of a word that was really there
  always @(posedge clk)
    if (!up) begin pos <= 0; c <= 0; w <= 0; e1 <= 0; e2 <= 0; iw <= 0; ovf <= 0; unf <= 0; seen <= 0; there <= 0; sh <= 0; out <= 0; end
    else begin
      e1 <= endw; e2 <= e1;
      if (bit_) begin
        sh <= {sh[30:0], b}; seen <= seen == 32 ? 6'd32 : seen + 6'd1; out <= load ? val : out << 1;
        if (pos < 8) c <= {c[6:0], b};
        pos <= (pos == 39 && !rd) ? 6'd8 : pos == 47 ? 6'd16 : pos + 6'd1;
        if (endw) begin iw <= w; w <= w + 3'd1; end
        if (load) begin w <= nw; there <= c[7:4] == 8 && mine && rxn != 0; end
      end
      if (idle) begin pos <= 0; w <= 0; seen <= 0; end       // CS_n high ends the frame wherever it is
      for (i = 0; i < 2; i = i + 1) begin
        if (e2 && c4 && sh[31]) begin ovf[i] <= 0; unf[i] <= 0; end
        if (e1 && c[7:4] == 6 && c[3:0] == i && tx_count[i*3 +: 3] >= 4) ovf[i] <= 1;
        if (bit_ && pos == 47 && c[7:4] == 8 && c[3:0] == i && !there) unf[i] <= 1;
      end
    end
  integer k;
  always @* begin
    assume (!(bit_ && gap != 0));                   // SCK is at most clk/4
    // ---- each completed word does exactly one thing, once, with the right data
    s_word:  assert (!up || !(e1 || e2) || word == sh);
    s_idx:   assert (!up || !e1 || widx == iw);
    s_imem:  assert (!up || imem_we == (e1 && c[7:4] == 1));
    s_cfg:   assert (!up || cfg_we == {e1 && c == 8'h21, e1 && c == 8'h20});
    s_pin:   assert (!up || pin_we == (e1 && c[7:4] == 3));
    s_ctrl:  assert (!up || ctrl_we == (e2 && c4));
    s_irq:   assert (!up || (irq_set == (e1 && c[7:4] == 5 ? sh[7:0] : 8'd0) && irq_clr == (e1 && c[7:4] == 5 ? sh[15:8] : 8'd0)));
    s_push:  assert (!up || tx_push == {e1 && c == 8'h61, e1 && c == 8'h60});
    s_pop:   assert (!up || rx_pop == {pop && c == 8'h81, pop && c == 8'h80});
    s_err:   assert (!up || (v_tx_ovf == ovf && v_rx_unf == unf));
    // ---- hints
    i_sync:  assert (!up || (v_sck_s == sck_h && v_cs_s == cs_h && v_mosi_s == mosi_h));
    i_pos:   assert (!up || (pos < (pos < 8 || rd ? 48 : 40) && w <= 7 && seen <= 32));
    for (k = 0; k < 8; k = k + 1) if (up && pos < 8 && k < pos) assert (c[k] == sh[k]);
    i_phase: assert (!up || v_phase == (pos < 8 ? 0 : data ? 2 : 1));
    i_bits:  assert (!up || v_bits == (pos < 8 ? pos : data ? pos - (rd ? 16 : 8) : pos - 8));
    i_cmd:   assert (!up || pos < 8 || v_cmd == c);
    i_wr:    assert (!up || v_wr == e1);
    i_old:   assert (!up || !(e1 || e2) || (pos < 8 || v_cmd == c));
    i_keep:  assert (!up || !(e1 || e2) || (gap != 0 && !rd && (pos == 8 || pos == 0) && v_cmd == c));
    i_gap:   assert (!up || ((!e1 || gap == 3) && (!e2 || gap == 2)));
    i_widx:  assert (!up || v_widx == (e1 ? w - 3'd1 : w));
    i_iw:    assert (!up || !e1 || (pos == 8 && iw == w - 3'd1));
    i_seen:  assert (!up || pos == 0 || seen >= (pos > 32 ? 32 : pos));
    i_seen2: assert (!up || !(e1 && pos >= 8) || seen == 32);
    i_there: assert (!up || !(rd && data) || v_rvalid == there);
    for (k = 0; k < 32; k = k + 1) if (up && !(rd && data) && k < seen) assert (word[k] == sh[k]);
    for (k = 0; k < 32; k = k + 1) if (up && rd && data && k >= pos - 16) assert (word[k] == out[k]);
    // ---- MISO: the chosen word, highest bit first; while sending, "there is room"; otherwise 0
    s_miso:  assert (!up || miso == (data && (rd ? out[31] : c[7:4] == 6 && mine && txn < 4)));
  end
`ifdef COVER
  reg [8:0] t = 0; always @(posedge clk) t <= t + 9'd1;
  always @* assume (sck == t[1] && cs_n == (t < 9'd5));      // one plain frame at full speed; the solver picks the bits
  always @* c_run: cover (up && tx_push == 1 && word[0] && word[30:24] == 7'h41);
`endif
endmodule
