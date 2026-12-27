// Dual-port block RAM, one clock, two clocks from address to data.
`default_nettype none
module zed_ram #(parameter AW = 17, DEPTH = 98304) (
    input  wire          clk,
    input  wire          a_we, input wire [AW-1:0] a_addr, input wire [31:0] a_din, output reg [31:0] a_dout,
    input  wire          b_we, input wire [AW-1:0] b_addr, input wire [31:0] b_din, output reg [31:0] b_dout
);
  (* ram_style = "block" *) reg [31:0] mem [0:DEPTH-1];
  reg [31:0] a_q, b_q;
  always @(posedge clk) begin if (a_we) mem[a_addr] <= a_din; a_q <= mem[a_addr]; a_dout <= a_q; end
  always @(posedge clk) begin if (b_we) mem[b_addr] <= b_din; b_q <= mem[b_addr]; b_dout <= b_q; end
endmodule
`default_nettype wire
