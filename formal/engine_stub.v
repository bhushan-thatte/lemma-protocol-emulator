// Stands in for the engine in core.sv: same ports, and outputs that do anything at all on every clock.
module lemma_engine (
    input clk, rst_n, en, restart, cfg_we, input [2:0] cfg_addr, input [31:0] cfg_data, output [5:0] fetch_a0, fetch_a1, input [19:0] fetch_d0, fetch_d1,
    input [15:0] pins_in, input [7:0] irq, output [7:0] irq_set, irq_clr, output [15:0] out_m, out_v, dir_m, dir_v,
    input [31:0] tx_head, input tx_empty, rx_full, output tx_pop, rx_push, output [31:0] rx_data, output stalled);
  (* anyseq *) reg [126:0] z;
  assign {fetch_a0, fetch_a1, irq_set, irq_clr, out_m, out_v, dir_m, dir_v, tx_pop, rx_push, rx_data, stalled} = z;
endmodule
