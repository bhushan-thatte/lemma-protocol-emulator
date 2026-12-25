/*
 * Lemma: a programmable protocol engine for Tiny Tapeout (IHP SG13CMOS5L)
 * Copyright (c) 2026 Bhushan Thatte
 * SPDX-License-Identifier: Apache-2.0
 */
`default_nettype none
/* verilator lint_off DECLFILENAME */
module tt_um_bhushan_thatte_lemma (
    input  wire [7:0] ui_in,
    output wire [7:0] uo_out,
    input  wire [7:0] uio_in,
    output wire [7:0] uio_out,
    output wire [7:0] uio_oe,
    input  wire       ena,
    input  wire       clk,
    input  wire       rst_n
);
  localparam N = 2;                 // engines, 1 to 4

  // Release reset synchronously so every flop leaves it on the same edge.
  reg [1:0] rst_s;
  always @(posedge clk or negedge rst_n) if (!rst_n) rst_s <= 0; else rst_s <= {rst_s[0], 1'b1};
  wire rst_i = rst_s[1];

  wire imem_we, pin_we, ctrl_we;
  wire [N-1:0] cfg_we, tx_push, rx_pop, en, stalled;
  wire [2:0] widx;
  wire [31:0] word;
  wire [7:0] irq_set, irq_clr, irq;
  wire [N*32-1:0] rx_head;
  wire [N*3-1:0] tx_count, rx_count;
  wire [14:0] pads_out;

  lemma_host #(.N(N)) host (.clk(clk), .rst_n(rst_i), .sck(ui_in[4]), .cs_n(ui_in[5]), .mosi(ui_in[6]), .miso(uo_out[7]),
    .imem_we(imem_we), .cfg_we(cfg_we), .widx(widx), .word(word), .pin_we(pin_we), .ctrl_we(ctrl_we),
    .irq_set(irq_set), .irq_clr(irq_clr), .tx_push(tx_push), .rx_pop(rx_pop), .rx_head(rx_head),
    .tx_count(tx_count), .rx_count(rx_count), .irq(irq), .en(en), .stalled(stalled));
  lemma_core #(.N(N)) core (.clk(clk), .rst_n(rst_i), .pads_in({ui_in[7], ui_in[3:0], uio_in}), .pads_out(pads_out), .pads_oe(uio_oe),
    .imem_we(imem_we), .imem_addr(word[29:24]), .imem_data(word[19:0]), .cfg_we(cfg_we), .cfg_addr(widx), .cfg_data(word),
    .pin_we(pin_we), .ctrl_we(ctrl_we), .host_irq_set(irq_set), .host_irq_clr(irq_clr), .tx_push(tx_push), .rx_pop(rx_pop), .tx_data(word),
    .rx_head(rx_head), .tx_count(tx_count), .rx_count(rx_count), .irq(irq), .en(en), .stalled(stalled));
  assign uio_out = pads_out[7:0];
  assign uo_out[6:0] = pads_out[14:8];
  wire _unused = &{ena, 1'b0};
endmodule
