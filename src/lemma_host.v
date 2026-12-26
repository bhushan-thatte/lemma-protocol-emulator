// Host SPI slave, mode 0, oversampled by clk. Frame: 8-bit command, then 32-bit words, MSB first,
// repeated until CS_n rises. Reads insert one dummy byte after the command.
//   1x  instruction words   {2'b0, addr[5:0], 4'b0, instr[19:0]}
//   2e  configuration of engine e, registers 0,1,2... in order
//   3x  pin preset          {od_mask, pin_oe, 1'b0, pin_out[14:0]}
//   4x  control             {clear_errors, 7'b0, flush[7:0], restart[7:0], enable[7:0]}
//   5x  IRQ                 {16'b0, clear[7:0], set[7:0]}
//   6e  push to TX FIFO e        8e  pop from RX FIFO e (0 and an error flag when empty)
//       while pushing, MISO = 1 means there is room; valid 6 clocks after a word's last SCK rise,
//       so a host can stream at full speed without polling
//   9x  status: word 0 = {irq, 8'b0, rx_underflow, tx_overflow, stalled, enabled}, word 1 = FIFO levels
//   Ax  identity "LEM", engine count
// Writes work up to SCK = clk/4, reads up to clk/6: MISO moves just after each rising edge, which
// gives it almost a full SCK period to reach the host.
`default_nettype none
module lemma_host #(parameter N = 2) (
    input  wire         clk, rst_n,
    input  wire         sck, cs_n, mosi,
    output wire         miso,
    output wire         imem_we,
    output reg  [N-1:0] cfg_we,
    output reg  [2:0]   widx,
    output reg  [31:0]  word,
    output wire         pin_we,
    output reg          ctrl_we,
    output wire [7:0]   irq_set, irq_clr,
    output reg  [N-1:0] tx_push, rx_pop,
    input  wire [N*32-1:0] rx_head,
    input  wire [N*3-1:0]  tx_count, rx_count,
    input  wire [7:0]   irq,
    input  wire [N-1:0] en, stalled
);
  reg [2:0] sck_s;
  reg [1:0] cs_s, mosi_s;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin sck_s <= 3'b111; cs_s <= 2'b11; mosi_s <= 0; end
    else begin sck_s <= {sck_s[1:0], sck}; cs_s <= {cs_s[0], cs_n}; mosi_s <= {mosi_s[0], mosi}; end
  wire rise = sck_s[1] & ~sck_s[2] & ~cs_s[1];

  localparam CMD = 2'd0, DUMMY = 2'd1, DATA = 2'd2;
  reg [1:0]   phase;
  reg [4:0]   bits;
  reg [7:0]   cmd;
  reg         wr;                    // a full word sits in `word`
  reg         rvalid;                // the RX word being sent was really there
  reg [N-1:0] tx_ovf, rx_unf;
  wire last = phase == DATA ? bits == 5'd31 : bits == 5'd7;
  wire load = rise & last & cmd[7] & (phase != CMD);
  wire [2:0] nidx = phase == DATA ? widx + 3'd1 : 3'd0;

  // ---- read data
  reg [31:0] rx_sel, st0, st1;
  reg        rx_has, tx_room;
  integer i;
  always @* begin
    rx_sel = 0; rx_has = 0; tx_room = 0; st1 = 0;
    st0 = {irq, 8'd0, 16'd0};
    for (i = 0; i < N; i = i + 1) begin
      if (cmd[3:0] == i[3:0]) begin rx_sel = rx_head[i*32 +: 32]; rx_has = rx_count[i*3 +: 3] != 0; tx_room = ~tx_count[i*3 + 2]; end
      st0[i] = en[i]; st0[4 + i] = stalled[i]; st0[8 + i] = tx_ovf[i]; st0[12 + i] = rx_unf[i];
      st1[i*8 +: 3] = tx_count[i*3 +: 3]; st1[i*8 + 4 +: 3] = rx_count[i*3 +: 3];
    end
  end
  wire is_rx = cmd[7:4] == 4'h8;
  wire [31:0] rdata = is_rx ? (rx_has ? rx_sel : 32'd0) :
                      cmd[7:4] == 4'h9 ? (nidx[0] ? st1 : st0) :
                      cmd[7:4] == 4'hA ? {24'h4C454D, 5'd0, N[2:0]} : 32'd0;
  assign miso = phase == DATA & (cmd[7] ? word[31] : cmd[7:4] == 4'h6 & tx_room);

  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin phase <= CMD; bits <= 0; cmd <= 0; wr <= 0; widx <= 0; word <= 0; rvalid <= 0; end
    else begin
      wr <= 0;
      if (wr) widx <= widx + 3'd1;
      if (cs_s[1]) begin phase <= CMD; bits <= 0; widx <= 0; end
      else if (rise) begin
        bits <= last ? 5'd0 : bits + 5'd1;
        word <= load ? rdata : {word[30:0], mosi_s[1]};
        if (load) begin widx <= nidx; rvalid <= is_rx & rx_has; end
        case (phase)
          CMD:   if (last) begin cmd <= {word[6:0], mosi_s[1]}; phase <= word[6] ? DUMMY : DATA; end
          DUMMY: if (last) phase <= DATA;
          default: wr <= last & ~cmd[7];
        endcase
      end
    end

  // ---- write strobes, one clock after the last bit
  assign imem_we = wr & cmd[7:4] == 4'h1;
  assign pin_we  = wr & cmd[7:4] == 4'h3;
  // Control comes one clock later still, from a register: a restart selects the next fetch address, and decoding the
  // command in the same clock as the instruction read was the slowest path on the chip. `word` holds for 4 clocks.
  always @(posedge clk or negedge rst_n) if (!rst_n) ctrl_we <= 0; else ctrl_we <= wr & cmd[7:4] == 4'h4;
  assign irq_set = wr & cmd[7:4] == 4'h5 ? word[7:0]  : 8'd0;
  assign irq_clr = wr & cmd[7:4] == 4'h5 ? word[15:8] : 8'd0;
  // An RX word is popped one bit before its end, so the next one is ready at the word boundary.
  wire pop_now = rise & phase == DATA & bits == 5'd30 & is_rx & rvalid;
  integer j;
  always @* for (j = 0; j < N; j = j + 1) begin
    cfg_we[j]  = wr & cmd[7:4] == 4'h2 & cmd[3:0] == j[3:0];
    tx_push[j] = wr & cmd[7:4] == 4'h6 & cmd[3:0] == j[3:0];
    rx_pop[j]  = pop_now & cmd[3:0] == j[3:0];
  end
  integer k;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin tx_ovf <= 0; rx_unf <= 0; end
    else for (k = 0; k < N; k = k + 1) begin
      if (ctrl_we && word[31]) begin tx_ovf[k] <= 0; rx_unf[k] <= 0; end
      if (tx_push[k] && tx_count[k*3 + 2]) tx_ovf[k] <= 1;
      if (rise && phase == DATA && last && is_rx && !rvalid && cmd[3:0] == k[3:0]) rx_unf[k] <= 1;
    end
endmodule
