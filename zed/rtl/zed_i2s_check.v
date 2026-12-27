// Watches the I2S pins and knows nothing about the chip. It rebuilds each frame from the wires, compares it with the
// word the host sent, and measures the time between falling edges of LRCLK in clocks. Clear it only while the stream is stopped.
`default_nettype none
module zed_i2s_check (
    input  wire        clk, rst_n, clear,
    input  wire        sd, bclk, lrclk,
    input  wire        sent, input wire [31:0] sent_word,
    output reg  [31:0] frames, bad, tmin, tmax,
    output reg  [31:0] late                                    // clocks since the last frame: a dead stream shows here
);
  reg [31:0] q [0:15];
  reg [3:0]  wp, rp;
  reg        b1, l1, lr;                                       // lr: LRCLK at the previous BCLK rise
  reg [5:0]  n;                                                // bits since the frame's first data bit
  reg [62:0] sh;
  reg [31:0] per;
  reg        run, timed;
  wire       rise = bclk & ~b1;
  wire       fall_lr = ~lrclk & l1;
  // The last bit of the right slot arrives with LRCLK already low.
  wire       done = rise & run & lr & ~lrclk;
  wire [63:0] got = {sh, sd};                                  // left 16, zero 16, right 16, zero 16
  always @(posedge clk)
    if (!rst_n || clear) begin
      wp <= 0; rp <= 0; b1 <= 1; l1 <= 0; lr <= 0; n <= 0; sh <= 0; per <= 0; run <= 0; timed <= 0;
      frames <= 0; bad <= 0; tmin <= 32'hFFFFFFFF; tmax <= 0; late <= 0;
    end else begin
      if (sent) begin q[wp] <= sent_word; wp <= wp + 1'b1; end
      b1 <= bclk; l1 <= lrclk; late <= late + 1'b1;
      if (rise) begin
        lr <= lrclk; sh <= {sh[61:0], sd}; n <= n + 1'b1;
        if (!lrclk && (lr || !run)) begin n <= 0; run <= 1; end
        if (done) begin
          frames <= frames + 1'b1; late <= 0; rp <= rp + 1'b1;
          if (n != 6'd63 || got[47:32] != 0 || got[15:0] != 0 || {got[63:48], got[31:16]} != q[rp] || rp == wp) bad <= bad + 1'b1;
        end
      end
      per <= per + 1'b1;
      if (fall_lr) begin
        per <= 1; timed <= 1;
        if (timed) begin if (per < tmin) tmin <= per; if (per > tmax) tmax <= per; end
      end
    end
endmodule
`default_nettype wire
