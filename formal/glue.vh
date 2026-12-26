  // Shared by every proof: the loaded chip at a symbolic speed, and read-only views of engine state for hints.
  // prove.py connects the e_*, tx_* and rx_* wires after elaboration; the RTL itself is not touched.
`ifdef FAST
  wire [15:0] div = 16'd1;                          // covers and counterexamples only
`else
  (* anyconst *) reg [15:0] div;                    // every divider at once
`endif
  wire [15:0] D = div == 0 ? 16'd1 : div;           // clocks per tick
  wire [14:0] out; wire [7:0] oe; wire [2:0] txc, rxc; wire [31:0] rx_head;
  lemma_core #(.N(1)) core (.clk(clk), .rst_n(1'b1), .pads_in(pads), .pads_out(out), .pads_oe(oe),
    .imem_we(1'b0), .imem_addr(6'd0), .imem_data(20'd0), .cfg_we(1'b0), .cfg_addr(3'd0), .cfg_data(32'd0),
    .pin_we(1'b0), .ctrl_we(1'b0), .host_irq_set(8'd0), .host_irq_clr(8'd0), .tx_push(push), .rx_pop(pop),
    .tx_data(data), .rx_head(rx_head), .tx_count(txc), .rx_count(rxc), .irq(), .en(), .stalled());
  wire accept = push & (txc < 4);                   // the host sees a full FIFO and the chip refuses the word

  wire [1:0] e_wake; wire [5:0] e_tgt, e_pc, e_seq, e_wt, e_wb, e_ocnt, e_icnt; wire [4:0] e_delay; wire [31:0] e_x, e_y, e_osr, e_isr;
  wire [15:0] e_divc, e_div; wire [19:0] e_ir; wire e_bub, e_en, e_dz;
  wire [12:0] e_sync0, e_sync1; wire [14:0] e_out; wire [7:0] e_oe;
  wire [1:0] tx_rp, tx_wp, rx_rp, rx_wp; wire [31:0] tx_m0, tx_m1, tx_m2, tx_m3, rx_m0, rx_m1, rx_m2, rx_m3;
  function [31:0] txw(input [1:0] i); txw = i == 0 ? tx_m0 : i == 1 ? tx_m1 : i == 2 ? tx_m2 : tx_m3; endfunction
  function [31:0] rxw(input [1:0] i); rxw = i == 0 ? rx_m0 : i == 1 ? rx_m1 : i == 2 ? rx_m2 : rx_m3; endfunction
  wire [15:0] e_sub = D - 16'd1 - e_divc;           // clocks since the last tick took effect
  always @* begin
    assume (e_div == div);                          // the divider register holds that constant
`ifndef SPEC_ONLY
    g_en:   assert (e_en && !e_bub && e_wake == 0);
    g_tgt:  assert (e_tgt == e_ir[5:0]);
    g_div:  assert (e_divc < D && e_dz == (e_divc == 0));
    g_seq:  assert (e_seq == (e_pc == e_wt ? e_wb : e_pc + 6'd1));
    g_txp:  assert (txc <= 4 && tx_wp == tx_rp + txc[1:0]);
    g_rxp:  assert (rxc <= 4 && rx_wp == rx_rp + rxc[1:0]);
`endif
  end
  `include "prog.vh"                                // e_ir0, e_ir1...: the program words
