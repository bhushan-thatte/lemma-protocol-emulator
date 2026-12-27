// Everything on the board design that is plain Verilog, so the same source is simulated and built.
// The chip is the submitted top level, unchanged. Its pins go straight to the board:
//   uio 0,1 SDA, SCL of the audio codec     uio 2,3,4 I2S data out, bit clock, frame clock    ui 0 I2S data in
//   uio 5,6 display data, clock             uo 0..3   display D/C, reset, VDD off, VBAT off    uio 7, uo 4..6, ui 1..3 spare
// Address map (bytes): 0x000000 memory, 0x800000 host registers, 0x800080 checker registers.
`default_nettype none
module zed_sys #(parameter AW = 17, DEPTH = 98304) (
    input  wire        clk, rst_n,
    input  wire [31:0] awaddr, input wire [7:0] awlen, input wire awid, input wire awvalid, output wire awready,
    input  wire [31:0] wdata,  input wire wlast, input wire wvalid, output wire wready,
    output wire        bid,    output wire [1:0] bresp, output wire bvalid, input wire bready,
    input  wire [31:0] araddr, input wire [7:0] arlen, input wire arid, input wire arvalid, output wire arready,
    output wire        rid,    output wire [31:0] rdata, output wire [1:0] rresp, output wire rlast, output wire rvalid, input wire rready,
    input  wire [7:0]  uio_in, output wire [7:0] uio_out, uio_oe,
    input  wire        i2s_sd_in,
    output wire        oled_dc, oled_res_n, oled_vdd_n, oled_vbat_n,
    output wire [31:0] probe
);
  wire [21:0] addr;
  wire        we;
  wire [31:0] din, mdo, hdo;
  reg  [31:0] cdo, dout;
  zed_axi axi (.clk(clk), .rst_n(rst_n), .awaddr(awaddr), .awlen(awlen), .awid(awid), .awvalid(awvalid), .awready(awready),
    .wdata(wdata), .wlast(wlast), .wvalid(wvalid), .wready(wready), .bid(bid), .bresp(bresp), .bvalid(bvalid), .bready(bready),
    .araddr(araddr), .arlen(arlen), .arid(arid), .arvalid(arvalid), .arready(arready),
    .rid(rid), .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready),
    .addr(addr), .we(we), .din(din), .dout(dout));

  wire          sck, cs_n, mosi, miso, h_we, sent;
  wire [AW-1:0] h_addr;
  wire [31:0]   h_din, h_dout, sent_word;
  wire [2:0]    ctrl;
  zed_host #(.AW(AW)) host (.clk(clk), .rst_n(rst_n), .reg_we(we & addr[21] & ~addr[5]), .reg_addr(addr[4:0]), .reg_din(din), .reg_dout(hdo),
    .mem_addr(h_addr), .mem_we(h_we), .mem_din(h_din), .mem_dout(h_dout), .sck(sck), .cs_n(cs_n), .mosi(mosi), .miso(miso),
    .ctrl(ctrl), .sent(sent), .sent_word(sent_word));
  zed_ram #(.AW(AW), .DEPTH(DEPTH)) ram (.clk(clk), .a_we(we & ~addr[21]), .a_addr(addr[AW-1:0]), .a_din(din), .a_dout(mdo),
    .b_we(h_we), .b_addr(h_addr), .b_din(h_din), .b_dout(h_dout));

  wire [7:0] uo, ui;
  reg        chip_rst_n;
  always @(posedge clk) chip_rst_n <= rst_n & ctrl[0];
  assign ui = {1'b0, mosi, cs_n, sck, 3'b000, i2s_sd_in};
  tt_um_bhushan_thatte_lemma chip (.ui_in(ui), .uo_out(uo), .uio_in(uio_in), .uio_out(uio_out), .uio_oe(uio_oe),
    .ena(1'b1), .clk(clk), .rst_n(chip_rst_n));
  assign miso = uo[7];
  // After reset the chip drives 0, which would switch the display's supplies on in the wrong order. ctrl[1] holds them off.
  assign oled_dc     = uo[0];
  assign oled_res_n  = uo[1] & ctrl[1];
  assign oled_vdd_n  = uo[2] | ~ctrl[1];
  assign oled_vbat_n = uo[3] | ~ctrl[1];

  wire [31:0] frames, bad, tmin, tmax, late;
  wire        clear = we & addr[21] & addr[5];
  zed_i2s_check check (.clk(clk), .rst_n(rst_n & ctrl[2]), .clear(clear), .sd(uio_out[2] & uio_oe[2]), .bclk(uio_out[3] & uio_oe[3]),
    .lrclk(uio_out[4] & uio_oe[4]), .sent(sent), .sent_word(sent_word), .frames(frames), .bad(bad), .tmin(tmin), .tmax(tmax), .late(late));
  always @(posedge clk) begin
    case (addr[2:0]) 3'd0: cdo <= frames; 3'd1: cdo <= bad; 3'd2: cdo <= tmin; 3'd3: cdo <= tmax; 3'd4: cdo <= late; default: cdo <= 0; endcase
    dout <= !addr[21] ? mdo : addr[5] ? cdo : hdo;
  end
  assign probe = {uo, uio_oe, uio_out, uio_in};
endmodule
`default_nettype wire
