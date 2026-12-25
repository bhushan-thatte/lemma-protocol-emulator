// 4-deep word FIFO. Full and empty reflect the state before the clock edge.
`default_nettype none
module lemma_fifo (
    input  wire        clk, rst_n, flush,
    input  wire        push, pop,
    input  wire [31:0] din,
    output wire [31:0] head,
    output reg  [2:0]  count,
    output wire        full, empty
);
  reg [31:0] mem [0:3];
  reg [1:0] rp, wp;
  assign full  = count[2];
  assign empty = count == 3'd0;
  assign head  = mem[rp];
  wire do_push = push & ~full;
  wire do_pop  = pop & ~empty;
  integer i;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) for (i = 0; i < 4; i = i + 1) mem[i] <= 32'd0;
    else if (do_push) mem[wp] <= din;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin rp <= 0; wp <= 0; count <= 0; end
    else if (flush) begin rp <= 0; wp <= 0; count <= 0; end
    else begin
      if (do_push) wp <= wp + 2'd1;
      if (do_pop)  rp <= rp + 2'd1;
      count <= count + {2'b0, do_push} - {2'b0, do_pop};
    end
endmodule
