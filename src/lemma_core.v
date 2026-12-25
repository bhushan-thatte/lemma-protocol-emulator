// Engines, shared instruction memory, pins, IRQ flags and FIFOs behind a simple register bus.
`default_nettype none
module lemma_core #(parameter N = 2) (
    input  wire         clk, rst_n,
    input  wire [12:0]  pads_in,
    output wire [14:0]  pads_out,
    output wire [7:0]   pads_oe,
    input  wire         imem_we,
    input  wire [5:0]   imem_addr,
    input  wire [19:0]  imem_data,
    input  wire [N-1:0] cfg_we,
    input  wire [2:0]   cfg_addr,
    input  wire [31:0]  cfg_data,
    input  wire         pin_we,        // {od_mask, pin_oe, 1'b0, pin_out} preset
    input  wire         ctrl_we,       // data: [N-1:0] enable, [8+:N] restart, [16+:N] flush FIFOs
    input  wire [7:0]   host_irq_set, host_irq_clr,
    input  wire [N-1:0] tx_push, rx_pop,
    input  wire [31:0]  tx_data,
    output wire [N*32-1:0] rx_head,
    output wire [N*3-1:0]  tx_count, rx_count,
    output reg  [7:0]   irq,
    output reg  [N-1:0] en,
    output wire [N-1:0] stalled
);
  reg [12:0] sync0, sync1;
  reg [14:0] pin_out;
  reg [7:0]  pin_oe, od_mask;
  assign pads_oe  = pin_oe & ~(od_mask & pin_out[7:0]);
  assign pads_out = pin_out & ~{7'd0, od_mask};

  reg [19:0] imem [0:63];
  // Every flop in this library has a reset pin, so a known power-up state costs no area.
  integer k;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) for (k = 0; k < 64; k = k + 1) imem[k] <= 20'd0;
    else if (imem_we) imem[imem_addr] <= imem_data;

  wire [N*8-1:0]  is, ic;
  wire [N*16-1:0] om, ov, dm, dv;
  genvar g;
  generate for (g = 0; g < N; g = g + 1) begin : eng
    wire [5:0]  fa0, fa1;
    wire [31:0] tx_head, rx_data;
    wire tx_empty, rx_full, tx_pop, rx_push;
    wire restart = ctrl_we & cfg_data[8 + g];
    wire flush   = ctrl_we & cfg_data[16 + g];
    lemma_engine e (
      .clk(clk), .rst_n(rst_n), .en(en[g]), .restart(restart),
      .cfg_we(cfg_we[g]), .cfg_addr(cfg_addr), .cfg_data(cfg_data),
      .fetch_a0(fa0), .fetch_a1(fa1), .fetch_d0(imem[fa0]), .fetch_d1(imem[fa1]), .pins_in({3'd0, sync1}), .irq(irq),
      .irq_set(is[g*8 +: 8]), .irq_clr(ic[g*8 +: 8]),
      .out_m(om[g*16 +: 16]), .out_v(ov[g*16 +: 16]), .dir_m(dm[g*16 +: 16]), .dir_v(dv[g*16 +: 16]),
      .tx_head(tx_head), .tx_empty(tx_empty), .rx_full(rx_full),
      .tx_pop(tx_pop), .rx_push(rx_push), .rx_data(rx_data), .stalled(stalled[g]));
    /* verilator lint_off PINCONNECTEMPTY */
    lemma_fifo tx (.clk(clk), .rst_n(rst_n), .flush(flush), .push(tx_push[g]), .pop(tx_pop), .din(tx_data),
      .head(tx_head), .count(tx_count[g*3 +: 3]), .full(), .empty(tx_empty));
    lemma_fifo rx (.clk(clk), .rst_n(rst_n), .flush(flush), .push(rx_push), .pop(rx_pop[g]), .din(rx_data),
      .head(rx_head[g*32 +: 32]), .count(rx_count[g*3 +: 3]), .full(rx_full), .empty());
    /* verilator lint_on PINCONNECTEMPTY */
  end endgenerate

  // Merge engine writes; the highest-numbered engine wins on a shared pin. IRQ set beats clear.
  reg [15:0] o_n, d_n;
  reg [7:0]  s_all, c_all;
  integer i;
  always @* begin
    o_n = {1'b0, pin_out}; d_n = {8'd0, pin_oe}; s_all = host_irq_set; c_all = host_irq_clr;
    for (i = 0; i < N; i = i + 1) begin
      o_n = (o_n & ~om[i*16 +: 16]) | (ov[i*16 +: 16] & om[i*16 +: 16]);
      d_n = (d_n & ~dm[i*16 +: 16]) | (dv[i*16 +: 16] & dm[i*16 +: 16]);
      s_all = s_all | is[i*8 +: 8];
      c_all = c_all | ic[i*8 +: 8];
    end
  end
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      sync0 <= 0; sync1 <= 0; pin_out <= 0; pin_oe <= 0; od_mask <= 0; irq <= 0; en <= 0;
    end else begin
      sync0 <= pads_in; sync1 <= sync0;
      irq <= (irq & ~c_all) | s_all;
      if (pin_we) begin pin_out <= cfg_data[14:0]; pin_oe <= cfg_data[23:16]; od_mask <= cfg_data[31:24]; end
      else        begin pin_out <= o_n[14:0]; pin_oe <= d_n[7:0]; end
      if (ctrl_we) en <= cfg_data[N-1:0];
    end
  wire _unused = &{1'b0, o_n[15], d_n[15:8]};
endmodule
