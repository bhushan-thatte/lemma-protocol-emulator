// A stopwatch in ticks: time since `ev` was last high, as u whole ticks of D clocks plus r clocks (u stops at 63).
// lu:lr is the reading as if ev were low now, so on the clock of a change it says how long the old level lasted.
module age #(parameter [5:0] U0 = 0) (input wire clk, input wire ev, input wire [15:0] D,
    output wire [5:0] u, output wire [15:0] r, output wire [5:0] lu, output wire [15:0] lr);
  reg [5:0] pu = U0; reg [15:0] pr = 0;             // reading at the previous clock
  wire roll = pr + 16'd1 >= D;
  assign lr = roll ? 16'd0 : pr + 16'd1;
  assign lu = roll && pu != 6'd63 ? pu + 6'd1 : pu;
  assign u = ev ? 6'd0 : lu; assign r = ev ? 16'd0 : lr;
  always @(posedge clk) begin pu <= u; pr <= r; end
endmodule
