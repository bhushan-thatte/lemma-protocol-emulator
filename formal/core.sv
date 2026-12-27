// Everything between two engines and the host port: program memory, FIFOs, pins, flags, start and stop.
// The engines are replaced by engine_stub.v, whose outputs are free, so this holds whatever the engines do.
// Together with isa.sv it covers all of lemma_core.
`default_nettype none
module core (
    input wire clk, input wire [12:0] pads, input wire imem_we, input wire [5:0] imem_addr, input wire [19:0] imem_data, input wire [1:0] cfg_we,
    input wire [2:0] cfg_addr, input wire [31:0] cfg_data, input wire pin_we, ctrl_we, input wire [7:0] hset, hclr, input wire [1:0] push, pop, input wire [31:0] data);
  reg up = 0; always @(posedge clk) up <= 1;        // reset on the first clock
  wire [14:0] po; wire [7:0] poe, irq; wire [63:0] rxh; wire [5:0] txc, rxc; wire [1:0] en, st;
  lemma_core #(.N(2)) c (.clk(clk), .rst_n(up), .pads_in(pads), .pads_out(po), .pads_oe(poe), .imem_we(imem_we), .imem_addr(imem_addr), .imem_data(imem_data),
    .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_data(cfg_data), .pin_we(pin_we), .ctrl_we(ctrl_we), .host_irq_set(hset), .host_irq_clr(hclr),
    .tx_push(push), .rx_pop(pop), .tx_data(data), .rx_head(rxh), .tx_count(txc), .rx_count(rxc), .irq(irq), .en(en), .stalled(st));
  // ---- what each engine is given and what it does, connected by core.py
  wire [5:0] u_e0_fa0, e0_fa0; assign e0_fa0 = u_e0_fa0 + 6'd0;
  wire [5:0] u_e0_fa1, e0_fa1; assign e0_fa1 = u_e0_fa1 + 6'd0;
  wire [19:0] u_e0_fetch_d0, e0_fetch_d0; assign e0_fetch_d0 = u_e0_fetch_d0 + 20'd0;
  wire [19:0] u_e0_fetch_d1, e0_fetch_d1; assign e0_fetch_d1 = u_e0_fetch_d1 + 20'd0;
  wire [15:0] u_e0_pins_in, e0_pins_in; assign e0_pins_in = u_e0_pins_in + 16'd0;
  wire [7:0] u_e0_irq, e0_irq; assign e0_irq = u_e0_irq + 8'd0;
  wire [7:0] u_e0_irq_set, e0_irq_set; assign e0_irq_set = u_e0_irq_set + 8'd0;
  wire [7:0] u_e0_irq_clr, e0_irq_clr; assign e0_irq_clr = u_e0_irq_clr + 8'd0;
  wire [15:0] u_e0_out_m, e0_out_m; assign e0_out_m = u_e0_out_m + 16'd0;
  wire [15:0] u_e0_out_v, e0_out_v; assign e0_out_v = u_e0_out_v + 16'd0;
  wire [15:0] u_e0_dir_m, e0_dir_m; assign e0_dir_m = u_e0_dir_m + 16'd0;
  wire [15:0] u_e0_dir_v, e0_dir_v; assign e0_dir_v = u_e0_dir_v + 16'd0;
  wire [31:0] u_e0_tx_head, e0_tx_head; assign e0_tx_head = u_e0_tx_head + 32'd0;
  wire [0:0] u_e0_tx_empty, e0_tx_empty; assign e0_tx_empty = u_e0_tx_empty + 1'd0;
  wire [0:0] u_e0_rx_full, e0_rx_full; assign e0_rx_full = u_e0_rx_full + 1'd0;
  wire [0:0] u_e0_tx_pop, e0_tx_pop; assign e0_tx_pop = u_e0_tx_pop + 1'd0;
  wire [0:0] u_e0_rx_push, e0_rx_push; assign e0_rx_push = u_e0_rx_push + 1'd0;
  wire [31:0] u_e0_rx_data, e0_rx_data; assign e0_rx_data = u_e0_rx_data + 32'd0;
  wire [0:0] u_e0_stalled, e0_stalled; assign e0_stalled = u_e0_stalled + 1'd0;
  wire [0:0] u_e0_en, e0_en; assign e0_en = u_e0_en + 1'd0;
  wire [0:0] u_e0_restart, e0_restart; assign e0_restart = u_e0_restart + 1'd0;
  wire [0:0] u_e0_cfg_we, e0_cfg_we; assign e0_cfg_we = u_e0_cfg_we + 1'd0;
  wire [2:0] u_e0_cfg_addr, e0_cfg_addr; assign e0_cfg_addr = u_e0_cfg_addr + 3'd0;
  wire [31:0] u_e0_cfg_data, e0_cfg_data; assign e0_cfg_data = u_e0_cfg_data + 32'd0;
  wire [5:0] u_e1_fa0, e1_fa0; assign e1_fa0 = u_e1_fa0 + 6'd0;
  wire [5:0] u_e1_fa1, e1_fa1; assign e1_fa1 = u_e1_fa1 + 6'd0;
  wire [19:0] u_e1_fetch_d0, e1_fetch_d0; assign e1_fetch_d0 = u_e1_fetch_d0 + 20'd0;
  wire [19:0] u_e1_fetch_d1, e1_fetch_d1; assign e1_fetch_d1 = u_e1_fetch_d1 + 20'd0;
  wire [15:0] u_e1_pins_in, e1_pins_in; assign e1_pins_in = u_e1_pins_in + 16'd0;
  wire [7:0] u_e1_irq, e1_irq; assign e1_irq = u_e1_irq + 8'd0;
  wire [7:0] u_e1_irq_set, e1_irq_set; assign e1_irq_set = u_e1_irq_set + 8'd0;
  wire [7:0] u_e1_irq_clr, e1_irq_clr; assign e1_irq_clr = u_e1_irq_clr + 8'd0;
  wire [15:0] u_e1_out_m, e1_out_m; assign e1_out_m = u_e1_out_m + 16'd0;
  wire [15:0] u_e1_out_v, e1_out_v; assign e1_out_v = u_e1_out_v + 16'd0;
  wire [15:0] u_e1_dir_m, e1_dir_m; assign e1_dir_m = u_e1_dir_m + 16'd0;
  wire [15:0] u_e1_dir_v, e1_dir_v; assign e1_dir_v = u_e1_dir_v + 16'd0;
  wire [31:0] u_e1_tx_head, e1_tx_head; assign e1_tx_head = u_e1_tx_head + 32'd0;
  wire [0:0] u_e1_tx_empty, e1_tx_empty; assign e1_tx_empty = u_e1_tx_empty + 1'd0;
  wire [0:0] u_e1_rx_full, e1_rx_full; assign e1_rx_full = u_e1_rx_full + 1'd0;
  wire [0:0] u_e1_tx_pop, e1_tx_pop; assign e1_tx_pop = u_e1_tx_pop + 1'd0;
  wire [0:0] u_e1_rx_push, e1_rx_push; assign e1_rx_push = u_e1_rx_push + 1'd0;
  wire [31:0] u_e1_rx_data, e1_rx_data; assign e1_rx_data = u_e1_rx_data + 32'd0;
  wire [0:0] u_e1_stalled, e1_stalled; assign e1_stalled = u_e1_stalled + 1'd0;
  wire [0:0] u_e1_en, e1_en; assign e1_en = u_e1_en + 1'd0;
  wire [0:0] u_e1_restart, e1_restart; assign e1_restart = u_e1_restart + 1'd0;
  wire [0:0] u_e1_cfg_we, e1_cfg_we; assign e1_cfg_we = u_e1_cfg_we + 1'd0;
  wire [2:0] u_e1_cfg_addr, e1_cfg_addr; assign e1_cfg_addr = u_e1_cfg_addr + 3'd0;
  wire [31:0] u_e1_cfg_data, e1_cfg_data; assign e1_cfg_data = u_e1_cfg_data + 32'd0;
  wire [12:0] u_c_sync0, c_sync0; assign c_sync0 = u_c_sync0 + 13'd0;
  wire [12:0] u_c_sync1, c_sync1; assign c_sync1 = u_c_sync1 + 13'd0;
  wire [14:0] u_c_pin_out, c_pin_out; assign c_pin_out = u_c_pin_out + 15'd0;
  wire [7:0] u_c_pin_oe, c_pin_oe; assign c_pin_oe = u_c_pin_oe + 8'd0;
  wire [7:0] u_c_od, c_od; assign c_od = u_c_od + 8'd0;
  wire [1:0] u_t0rp, t0rp; assign t0rp = u_t0rp + 2'd0;
  wire [1:0] u_t1rp, t1rp; assign t1rp = u_t1rp + 2'd0;
  wire [1:0] u_r0rp, r0rp; assign r0rp = u_r0rp + 2'd0;
  wire [1:0] u_r1rp, r1rp; assign r1rp = u_r1rp + 2'd0;
  wire [1:0] u_t0wp, t0wp; assign t0wp = u_t0wp + 2'd0;
  wire [1:0] u_t1wp, t1wp; assign t1wp = u_t1wp + 2'd0;
  wire [1:0] u_r0wp, r0wp; assign r0wp = u_r0wp + 2'd0;
  wire [1:0] u_r1wp, r1wp; assign r1wp = u_r1wp + 2'd0;
  wire [31:0] u_t0m0, t0m0; assign t0m0 = u_t0m0 + 32'd0;
  wire [31:0] u_t0m1, t0m1; assign t0m1 = u_t0m1 + 32'd0;
  wire [31:0] u_t0m2, t0m2; assign t0m2 = u_t0m2 + 32'd0;
  wire [31:0] u_t0m3, t0m3; assign t0m3 = u_t0m3 + 32'd0;
  wire [31:0] u_t1m0, t1m0; assign t1m0 = u_t1m0 + 32'd0;
  wire [31:0] u_t1m1, t1m1; assign t1m1 = u_t1m1 + 32'd0;
  wire [31:0] u_t1m2, t1m2; assign t1m2 = u_t1m2 + 32'd0;
  wire [31:0] u_t1m3, t1m3; assign t1m3 = u_t1m3 + 32'd0;
  wire [31:0] u_r0m0, r0m0; assign r0m0 = u_r0m0 + 32'd0;
  wire [31:0] u_r0m1, r0m1; assign r0m1 = u_r0m1 + 32'd0;
  wire [31:0] u_r0m2, r0m2; assign r0m2 = u_r0m2 + 32'd0;
  wire [31:0] u_r0m3, r0m3; assign r0m3 = u_r0m3 + 32'd0;
  wire [31:0] u_r1m0, r1m0; assign r1m0 = u_r1m0 + 32'd0;
  wire [31:0] u_r1m1, r1m1; assign r1m1 = u_r1m1 + 32'd0;
  wire [31:0] u_r1m2, r1m2; assign r1m2 = u_r1m2 + 32'd0;
  wire [31:0] u_r1m3, r1m3; assign r1m3 = u_r1m3 + 32'd0;
  wire [19:0] u_im0, im0; assign im0 = u_im0 + 20'd0;
  wire [19:0] u_im1, im1; assign im1 = u_im1 + 20'd0;
  wire [19:0] u_im2, im2; assign im2 = u_im2 + 20'd0;
  wire [19:0] u_im3, im3; assign im3 = u_im3 + 20'd0;
  wire [19:0] u_im4, im4; assign im4 = u_im4 + 20'd0;
  wire [19:0] u_im5, im5; assign im5 = u_im5 + 20'd0;
  wire [19:0] u_im6, im6; assign im6 = u_im6 + 20'd0;
  wire [19:0] u_im7, im7; assign im7 = u_im7 + 20'd0;
  wire [19:0] u_im8, im8; assign im8 = u_im8 + 20'd0;
  wire [19:0] u_im9, im9; assign im9 = u_im9 + 20'd0;
  wire [19:0] u_im10, im10; assign im10 = u_im10 + 20'd0;
  wire [19:0] u_im11, im11; assign im11 = u_im11 + 20'd0;
  wire [19:0] u_im12, im12; assign im12 = u_im12 + 20'd0;
  wire [19:0] u_im13, im13; assign im13 = u_im13 + 20'd0;
  wire [19:0] u_im14, im14; assign im14 = u_im14 + 20'd0;
  wire [19:0] u_im15, im15; assign im15 = u_im15 + 20'd0;
  wire [19:0] u_im16, im16; assign im16 = u_im16 + 20'd0;
  wire [19:0] u_im17, im17; assign im17 = u_im17 + 20'd0;
  wire [19:0] u_im18, im18; assign im18 = u_im18 + 20'd0;
  wire [19:0] u_im19, im19; assign im19 = u_im19 + 20'd0;
  wire [19:0] u_im20, im20; assign im20 = u_im20 + 20'd0;
  wire [19:0] u_im21, im21; assign im21 = u_im21 + 20'd0;
  wire [19:0] u_im22, im22; assign im22 = u_im22 + 20'd0;
  wire [19:0] u_im23, im23; assign im23 = u_im23 + 20'd0;
  wire [19:0] u_im24, im24; assign im24 = u_im24 + 20'd0;
  wire [19:0] u_im25, im25; assign im25 = u_im25 + 20'd0;
  wire [19:0] u_im26, im26; assign im26 = u_im26 + 20'd0;
  wire [19:0] u_im27, im27; assign im27 = u_im27 + 20'd0;
  wire [19:0] u_im28, im28; assign im28 = u_im28 + 20'd0;
  wire [19:0] u_im29, im29; assign im29 = u_im29 + 20'd0;
  wire [19:0] u_im30, im30; assign im30 = u_im30 + 20'd0;
  wire [19:0] u_im31, im31; assign im31 = u_im31 + 20'd0;
  wire [19:0] u_im32, im32; assign im32 = u_im32 + 20'd0;
  wire [19:0] u_im33, im33; assign im33 = u_im33 + 20'd0;
  wire [19:0] u_im34, im34; assign im34 = u_im34 + 20'd0;
  wire [19:0] u_im35, im35; assign im35 = u_im35 + 20'd0;
  wire [19:0] u_im36, im36; assign im36 = u_im36 + 20'd0;
  wire [19:0] u_im37, im37; assign im37 = u_im37 + 20'd0;
  wire [19:0] u_im38, im38; assign im38 = u_im38 + 20'd0;
  wire [19:0] u_im39, im39; assign im39 = u_im39 + 20'd0;
  wire [19:0] u_im40, im40; assign im40 = u_im40 + 20'd0;
  wire [19:0] u_im41, im41; assign im41 = u_im41 + 20'd0;
  wire [19:0] u_im42, im42; assign im42 = u_im42 + 20'd0;
  wire [19:0] u_im43, im43; assign im43 = u_im43 + 20'd0;
  wire [19:0] u_im44, im44; assign im44 = u_im44 + 20'd0;
  wire [19:0] u_im45, im45; assign im45 = u_im45 + 20'd0;
  wire [19:0] u_im46, im46; assign im46 = u_im46 + 20'd0;
  wire [19:0] u_im47, im47; assign im47 = u_im47 + 20'd0;
  wire [19:0] u_im48, im48; assign im48 = u_im48 + 20'd0;
  wire [19:0] u_im49, im49; assign im49 = u_im49 + 20'd0;
  wire [19:0] u_im50, im50; assign im50 = u_im50 + 20'd0;
  wire [19:0] u_im51, im51; assign im51 = u_im51 + 20'd0;
  wire [19:0] u_im52, im52; assign im52 = u_im52 + 20'd0;
  wire [19:0] u_im53, im53; assign im53 = u_im53 + 20'd0;
  wire [19:0] u_im54, im54; assign im54 = u_im54 + 20'd0;
  wire [19:0] u_im55, im55; assign im55 = u_im55 + 20'd0;
  wire [19:0] u_im56, im56; assign im56 = u_im56 + 20'd0;
  wire [19:0] u_im57, im57; assign im57 = u_im57 + 20'd0;
  wire [19:0] u_im58, im58; assign im58 = u_im58 + 20'd0;
  wire [19:0] u_im59, im59; assign im59 = u_im59 + 20'd0;
  wire [19:0] u_im60, im60; assign im60 = u_im60 + 20'd0;
  wire [19:0] u_im61, im61; assign im61 = u_im61 + 20'd0;
  wire [19:0] u_im62, im62; assign im62 = u_im62 + 20'd0;
  wire [19:0] u_im63, im63; assign im63 = u_im63 + 20'd0;
  wire [1279:0] im = {im63, im62, im61, im60, im59, im58, im57, im56, im55, im54, im53, im52, im51, im50, im49, im48, im47, im46, im45, im44, im43, im42, im41, im40, im39, im38, im37, im36, im35, im34, im33, im32, im31, im30, im29, im28, im27, im26, im25, im24, im23, im22, im21, im20, im19, im18, im17, im16, im15, im14, im13, im12, im11, im10, im9, im8, im7, im6, im5, im4, im3, im2, im1, im0};
  wire [19:0] m_A = im[A * 20 +: 20];
  // ---- program memory: follow one address, which may be any address
  (* anyconst *) reg [5:0] A; reg [19:0] word;
  // ---- the rest of the state, as the datasheet describes it
  reg [14:0] pin; reg [7:0] oe, od, flag; reg [1:0] run; reg [12:0] was0, was1;
  (* mem2reg *) reg [31:0] tq0 [0:3]; (* mem2reg *) reg [31:0] tq1 [0:3]; (* mem2reg *) reg [31:0] rq0 [0:3]; (* mem2reg *) reg [31:0] rq1 [0:3]; reg [2:0] tn0, tn1, rn0, rn1;
  integer i;
`define QUEUE(q, n, fl, pu, po, d) \
    if (!up || (fl)) n <= 0; else begin \
      if ((po) && n != 0) for (i = 0; i < 3; i = i + 1) q[i] <= q[i+1]; \
      if ((pu) && n != 4) q[n - ((po) && n != 0)] <= d; \
      n <= n + ((pu) && n != 4) - ((po) && n != 0); end
  always @(posedge clk) begin
    was0 <= up ? pads : 13'd0; was1 <= up ? was0 : 13'd0;
    if (!up) word <= 0; else if (imem_we && imem_addr == A) word <= imem_data;
    if (!up) run <= 0; else if (ctrl_we) run <= cfg_data[1:0];
    if (!up) od <= 0; else if (pin_we) od <= cfg_data[31:24];
    for (i = 0; i < 15; i = i + 1)                  // the host wins, then engine 1, then engine 0
      pin[i] <= !up ? 1'b0 : pin_we ? cfg_data[i] : e1_out_m[i] ? e1_out_v[i] : e0_out_m[i] ? e0_out_v[i] : pin[i];
    for (i = 0; i < 8; i = i + 1) begin
      oe[i] <= !up ? 1'b0 : pin_we ? cfg_data[16 + i] : e1_dir_m[i] ? e1_dir_v[i] : e0_dir_m[i] ? e0_dir_v[i] : oe[i];
      flag[i] <= !up ? 1'b0 : (hset[i] || e0_irq_set[i] || e1_irq_set[i]) ? 1'b1 : (hclr[i] || e0_irq_clr[i] || e1_irq_clr[i]) ? 1'b0 : flag[i];   // set wins
    end
    `QUEUE(tq0, tn0, ctrl_we && cfg_data[16], push[0], e0_tx_pop, data)
    `QUEUE(tq1, tn1, ctrl_we && cfg_data[17], push[1], e1_tx_pop, data)
    `QUEUE(rq0, rn0, ctrl_we && cfg_data[16], e0_rx_push, pop[0], e0_rx_data)
    `QUEUE(rq1, rn1, ctrl_we && cfg_data[17], e1_rx_push, pop[1], e1_rx_data)
  end
  integer k;
  always @* begin
    m_word:  assert (!up || m_A == word);
    m_r00:   assert (e0_fetch_d0 == im[e0_fa0 * 20 +: 20]);
    m_r01:   assert (e0_fetch_d1 == im[e0_fa1 * 20 +: 20]);
    m_r10:   assert (e1_fetch_d0 == im[e1_fa0 * 20 +: 20]);
    m_r11:   assert (e1_fetch_d1 == im[e1_fa1 * 20 +: 20]);
    m_f0:    assert (!up || ((e0_fa0 != A || e0_fetch_d0 == word) && (e0_fa1 != A || e0_fetch_d1 == word)));
    m_f1:    assert (!up || ((e1_fa0 != A || e1_fetch_d0 == word) && (e1_fa1 != A || e1_fetch_d1 == word)));
    s_in:    assert (!up || (e0_pins_in == {3'd0, was1} && e1_pins_in == {3'd0, was1}));       // both engines see the pins of two clocks ago
    s_was:   assert (!up || (c_sync0 == was0 && c_sync1 == was1));
    p_state: assert (!up || (c_pin_out == pin && c_pin_oe == oe && c_od == od));
    p_push:  assert (!up || poe == (oe & ~(od & pin[7:0])));            // open drain lets go instead of driving a 1
    p_out:   assert (!up || (po == (pin & ~{7'd0, od}) && (poe & od & po[7:0]) == 0));
    f_irq:   assert (!up || (irq == flag && e0_irq == flag && e1_irq == flag));
    c_run:   assert (!up || (en == run && e0_en == run[0] && e1_en == run[1]));
    c_start: assert (e0_restart == (ctrl_we && cfg_data[8]) && e1_restart == (ctrl_we && cfg_data[9]));
    c_cfg:   assert (e0_cfg_we == cfg_we[0] && e1_cfg_we == cfg_we[1] && e0_cfg_data == cfg_data && e1_cfg_data == cfg_data && e0_cfg_addr == cfg_addr && e1_cfg_addr == cfg_addr);
    c_stall: assert (st == {e1_stalled, e0_stalled});
    q_t0n:   assert (!up || (txc[2:0] == tn0 && tn0 <= 4 && e0_tx_empty == (tn0 == 0)));
    q_t0p:   assert (!up || t0wp == t0rp + tn0[1:0]);
    for (k = 0; k < 4; k = k + 1) if (up && k < tn0) assert ((({t0m3, t0m2, t0m1, t0m0} >> (32 * ((t0rp + k) & 3))) & 128'hFFFFFFFF) == tq0[k]);
    q_t0h:   assert (!up || tn0 == 0 || e0_tx_head == tq0[0]);
    q_t1n:   assert (!up || (txc[5:3] == tn1 && tn1 <= 4 && e1_tx_empty == (tn1 == 0)));
    q_t1p:   assert (!up || t1wp == t1rp + tn1[1:0]);
    for (k = 0; k < 4; k = k + 1) if (up && k < tn1) assert ((({t1m3, t1m2, t1m1, t1m0} >> (32 * ((t1rp + k) & 3))) & 128'hFFFFFFFF) == tq1[k]);
    q_t1h:   assert (!up || tn1 == 0 || e1_tx_head == tq1[0]);
    q_r0n:   assert (!up || (rxc[2:0] == rn0 && rn0 <= 4 && e0_rx_full == (rn0 == 4)));
    q_r0p:   assert (!up || r0wp == r0rp + rn0[1:0]);
    for (k = 0; k < 4; k = k + 1) if (up && k < rn0) assert ((({r0m3, r0m2, r0m1, r0m0} >> (32 * ((r0rp + k) & 3))) & 128'hFFFFFFFF) == rq0[k]);
    q_r0h:   assert (!up || rn0 == 0 || rxh[31:0] == rq0[0]);
    q_r1n:   assert (!up || (rxc[5:3] == rn1 && rn1 <= 4 && e1_rx_full == (rn1 == 4)));
    q_r1p:   assert (!up || r1wp == r1rp + rn1[1:0]);
    for (k = 0; k < 4; k = k + 1) if (up && k < rn1) assert ((({r1m3, r1m2, r1m1, r1m0} >> (32 * ((r1rp + k) & 3))) & 128'hFFFFFFFF) == rq1[k]);
    q_r1h:   assert (!up || rn1 == 0 || rxh[63:32] == rq1[0]);
  end
endmodule
