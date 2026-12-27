// AXI4 slave to a plain word port, one transaction at a time. Made for the JTAG-to-AXI master, so it is simple, not fast.
// 32-bit INCR bursts of any legal length. Reads take 3 clocks to come back on `rdata`.
`default_nettype none
module zed_axi (
    input  wire        clk, rst_n,
    input  wire [31:0] awaddr, input wire [7:0] awlen, input wire awid, input wire awvalid, output wire awready,
    input  wire [31:0] wdata,  input wire wlast, input wire wvalid, output wire wready,
    output reg         bid,    output wire [1:0] bresp, output wire bvalid, input wire bready,
    input  wire [31:0] araddr, input wire [7:0] arlen, input wire arid, input wire arvalid, output wire arready,
    output reg         rid,    output reg [31:0] rdata, output wire [1:0] rresp, output wire rlast, output wire rvalid, input wire rready,
    output reg  [21:0] addr,                                  // word address; bit 21 selects registers
    output wire        we, output wire [31:0] din, input wire [31:0] dout
);
  localparam IDLE = 3'd0, WR = 3'd1, RESP = 3'd2, RWAIT = 3'd3, RDATA = 3'd4;
  reg [2:0] st;
  reg [7:0] left;
  reg [1:0] lat;
  assign awready = st == IDLE;
  assign arready = st == IDLE & ~awvalid;
  assign wready  = st == WR;
  assign we      = wready & wvalid;
  assign din     = wdata;
  assign bvalid  = st == RESP;
  assign rvalid  = st == RDATA;
  assign rlast   = left == 0;
  assign bresp   = 2'b00;
  assign rresp   = 2'b00;
  always @(posedge clk)
    if (!rst_n) begin st <= IDLE; left <= 0; lat <= 0; addr <= 0; bid <= 0; rid <= 0; rdata <= 0; end
    else case (st)
      IDLE:
        if (awvalid) begin addr <= awaddr[23:2]; bid <= awid; st <= WR; end
        else if (arvalid) begin addr <= araddr[23:2]; rid <= arid; left <= arlen; lat <= 0; st <= RWAIT; end
      WR:    if (wvalid) begin addr <= addr + 1'b1; if (wlast) st <= RESP; end
      RESP:  if (bready) st <= IDLE;
      RWAIT: begin lat <= lat + 1'b1; if (lat == 2'd3) begin rdata <= dout; st <= RDATA; end end
      RDATA: if (rready) begin addr <= addr + 1'b1; left <= left - 1'b1; st <= rlast ? IDLE : RWAIT; end
      default: st <= IDLE;
    endcase
  wire _unused = &{awlen, awaddr[31:24], awaddr[1:0], araddr[31:24], araddr[1:0], 1'b0};
endmodule
`default_nettype wire
