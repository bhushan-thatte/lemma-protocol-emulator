// ZedBoard top: clocks, pads, and AMD's JTAG-to-AXI master and logic analyser. Everything else is in zed_sys.
`default_nettype none
module zed_top (
    input  wire       gclk,                                    // 100 MHz
    inout  wire       ac_sda, ac_scl,
    output wire       ac_adr0, ac_adr1, ac_mclk, ac_sdata_o, ac_bclk, ac_lrclk,
    input  wire       ac_sdata_i,
    output wire       oled_dc, oled_res_n, oled_sclk, oled_sdin, oled_vdd_n, oled_vbat_n,
    output wire [7:0] led
);
  // 100 MHz x 9 = 900 MHz, /15 = 60 MHz for the chip, /75 = 12 MHz for the codec. One source, so audio cannot drift.
  wire fb, c60, c12, clk, mclk, locked;
  MMCME2_BASE #(.CLKIN1_PERIOD(10.0), .CLKFBOUT_MULT_F(9.0), .DIVCLK_DIVIDE(1), .CLKOUT0_DIVIDE_F(15.0), .CLKOUT1_DIVIDE(75)) mmcm (
    .CLKIN1(gclk), .CLKFBIN(fb), .CLKFBOUT(fb), .CLKFBOUTB(), .CLKOUT0(c60), .CLKOUT0B(), .CLKOUT1(c12), .CLKOUT1B(),
    .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .LOCKED(locked), .PWRDWN(1'b0), .RST(1'b0));
  BUFG b60 (.I(c60), .O(clk));
  BUFG b12 (.I(c12), .O(mclk));
  ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) mclk_pad (.Q(ac_mclk), .C(mclk), .CE(1'b1), .D1(1'b1), .D2(1'b0), .R(1'b0), .S(1'b0));
  reg [3:0] r = 4'd0;
  always @(posedge clk or negedge locked) if (!locked) r <= 4'd0; else r <= {r[2:0], 1'b1};
  wire rst_n = r[3];

  wire [31:0] awaddr, wdata, araddr, rdata, probe;
  wire [7:0]  awlen, arlen;
  wire        awid, awvalid, awready, wlast, wvalid, wready, bid, bvalid, bready, arid, arvalid, arready, rid, rlast, rvalid, rready;
  wire [1:0]  bresp, rresp;
  jtag_axi_0 jtag (.aclk(clk), .aresetn(rst_n),
    .m_axi_awid(awid), .m_axi_awaddr(awaddr), .m_axi_awlen(awlen), .m_axi_awsize(), .m_axi_awburst(), .m_axi_awlock(), .m_axi_awcache(),
    .m_axi_awprot(), .m_axi_awqos(), .m_axi_awvalid(awvalid), .m_axi_awready(awready),
    .m_axi_wdata(wdata), .m_axi_wstrb(), .m_axi_wlast(wlast), .m_axi_wvalid(wvalid), .m_axi_wready(wready),
    .m_axi_bid(bid), .m_axi_bresp(bresp), .m_axi_bvalid(bvalid), .m_axi_bready(bready),
    .m_axi_arid(arid), .m_axi_araddr(araddr), .m_axi_arlen(arlen), .m_axi_arsize(), .m_axi_arburst(), .m_axi_arlock(), .m_axi_arcache(),
    .m_axi_arprot(), .m_axi_arqos(), .m_axi_arvalid(arvalid), .m_axi_arready(arready),
    .m_axi_rid(rid), .m_axi_rdata(rdata), .m_axi_rresp(rresp), .m_axi_rlast(rlast), .m_axi_rvalid(rvalid), .m_axi_rready(rready));

  wire [7:0] uio_in, uio_out, uio_oe;
  zed_sys sys (.clk(clk), .rst_n(rst_n), .awaddr(awaddr), .awlen(awlen), .awid(awid), .awvalid(awvalid), .awready(awready),
    .wdata(wdata), .wlast(wlast), .wvalid(wvalid), .wready(wready), .bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
    .araddr(araddr), .arlen(arlen), .arid(arid), .arvalid(arvalid), .arready(arready),
    .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
    .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe), .i2s_sd_in(ac_sdata_i),
    .oled_dc(oled_dc), .oled_res_n(oled_res_n), .oled_vdd_n(oled_vdd_n), .oled_vbat_n(oled_vbat_n), .probe(probe));

  IOBUF sda (.IO(ac_sda), .O(uio_in[0]), .I(uio_out[0]), .T(~uio_oe[0]));
  IOBUF scl (.IO(ac_scl), .O(uio_in[1]), .I(uio_out[1]), .T(~uio_oe[1]));
  assign uio_in[7:2] = uio_out[7:2] & uio_oe[7:2];             // output-only pads read back their own level
  assign ac_sdata_o = uio_out[2];
  assign ac_bclk    = uio_out[3];
  assign ac_lrclk   = uio_out[4];
  assign oled_sdin  = uio_out[5];
  assign oled_sclk  = uio_out[6];
  assign ac_adr0 = 1'b1;                                       // I2C address 0x3B. ADR0 must stay still, or the codec leaves I2C mode
  assign ac_adr1 = 1'b1;
  reg [25:0] beat = 26'd0;
  always @(posedge clk) beat <= beat + 1'b1;
  assign led = {beat[25], rst_n, ~oled_vbat_n, uio_out[6], uio_out[4], uio_out[3], ~uio_in[1], ~uio_in[0]};

  (* keep = "true" *) reg [31:0] seen;
  always @(posedge clk) seen <= probe;
  ila_0 ila (.clk(clk), .probe0(seen));
endmodule
`default_nettype wire
