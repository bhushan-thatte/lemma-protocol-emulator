// Exposes architectural state for lockstep comparison. Simulation only.
`default_nettype none
module tb_core (
    input wire clk, rst_n, input wire [12:0] pads_in, output wire [14:0] pads_out, output wire [7:0] pads_oe,
    input wire imem_we, input wire [5:0] imem_addr, input wire [19:0] imem_data,
    input wire [1:0] cfg_we, input wire [2:0] cfg_addr, input wire [31:0] cfg_data, input wire pin_we, ctrl_we,
    input wire [7:0] hset, hclr, input wire [1:0] tx_push, rx_pop, input wire [31:0] tx_data,
    output wire [31:0] st [0:29]);
  wire [63:0] rxh; wire [5:0] txc, rxc; wire [7:0] irq; wire [1:0] en, stalled;
  lemma_core #(.N(2)) dut (.clk(clk), .rst_n(rst_n), .pads_in(pads_in), .pads_out(pads_out), .pads_oe(pads_oe),
    .imem_we(imem_we), .imem_addr(imem_addr), .imem_data(imem_data), .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_data(cfg_data),
    .pin_we(pin_we), .ctrl_we(ctrl_we), .host_irq_set(hset), .host_irq_clr(hclr), .tx_push(tx_push), .rx_pop(rx_pop), .tx_data(tx_data),
    .rx_head(rxh), .tx_count(txc), .rx_count(rxc), .irq(irq), .en(en), .stalled(stalled));
  genvar g;
  generate for (g = 0; g < 2; g = g + 1) begin : s
    assign st[g*14+0] = {26'd0, dut.eng[g].e.pc};    assign st[g*14+1] = dut.eng[g].e.x;
    assign st[g*14+2] = dut.eng[g].e.y;              assign st[g*14+3] = dut.eng[g].e.isr;
    assign st[g*14+4] = dut.eng[g].e.osr;            assign st[g*14+5] = {26'd0, dut.eng[g].e.icnt};
    assign st[g*14+6] = {26'd0, dut.eng[g].e.ocnt};  assign st[g*14+7] = dut.eng[g].e.crc;
    assign st[g*14+8] = dut.eng[g].e.timer;          assign st[g*14+9] = {27'd0, dut.eng[g].e.delay};
    assign st[g*14+10] = {dut.eng[g].e.wake == 2 ? 20'd0 : dut.eng[g].e.ir, 9'd0, dut.eng[g].e.bub, stalled[g], dut.eng[g].e.irqwait};
    assign st[g*14+11] = {29'd0, txc[g*3+:3]};       assign st[g*14+12] = {29'd0, rxc[g*3+:3]};
    assign st[g*14+13] = rxc[g*3+:3] == 0 ? 32'd0 : rxh[g*32+:32];
  end endgenerate
  assign st[28] = {8'd0, irq, 1'b0, pads_out};
  assign st[29] = {24'd0, pads_oe};
endmodule
