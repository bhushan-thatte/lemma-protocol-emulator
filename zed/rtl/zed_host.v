// The host: stands in for the microcontroller next to the chip and talks to it only through the chip's SPI port.
// It sends single frames on request, and keeps the FIFOs of both engines served from memory in the background,
// so one engine can stream while the other is being reprogrammed. Writes run at SCK = clk/4, reads at clk/6.
//
// Registers (word addresses). Channel e = engine number, base 8 + 8e.
//   0 identity   1 control: [0] chip out of reset  [1] display power allowed  [2] check the I2S pins
//   2 frame memory address   3 frame start: [7:0] command, [15:8] words. Reads store their words at the same address
//   4 [0] frame busy, [1] send 0, [2] receive 0, [3] send 1, [4] receive 1 busy, [15:8] chip errors seen so far
//   5, 6 last status words read from the chip   7 clock counter
//   base+0 send address   +1 send length in FIFO words   +2 [0] repeat [1] mono: each 16-bit half fills both channels
//   +3 receive address    +4 receive length              +5 start: [0] send [1] receive, stop: [2] send [3] receive
//   +6 words sent         +7 words received
`default_nettype none
module zed_host #(parameter AW = 17) (
    input  wire          clk, rst_n,
    input  wire          reg_we, input wire [4:0] reg_addr, input wire [31:0] reg_din, output reg [31:0] reg_dout,
    output reg  [AW-1:0] mem_addr, output reg mem_we, output reg [31:0] mem_din, input wire [31:0] mem_dout,
    output reg           sck, cs_n, mosi, input wire miso,
    output reg  [2:0]    ctrl,
    output reg           sent, output reg [31:0] sent_word     // engine 1 words, for the checker
);
  // ---- registers
  reg          freq;
  reg [AW-1:0] faddr;
  reg [7:0]    fcmd, fn;
  reg [31:0]   st0, st1, cyc;
  reg [3:0]    err;
  reg [AW-1:0] txa [0:1], rxa [0:1];
  reg [AW:0]   txl [0:1], rxl [0:1], txi [0:1], rxi [0:1];
  reg [1:0]    txc [0:1];
  reg [31:0]   txn [0:1], rxn [0:1];
  reg [1:0]    txb, rxb;                                       // busy, per engine

  // ---- frame sequencer
  localparam IDLE = 4'd0, SETUP = 4'd1, LOW = 4'd2, HIGH = 4'd3, NEXT = 4'd4, FETCH = 4'd5, STORE = 4'd6, TAIL = 4'd7, GAP = 4'd8;
  localparam USER = 2'd0, STAT = 2'd1, SEND = 2'd2, RECV = 2'd3;
  reg [3:0]  st;
  reg [1:0]  kind;
  reg        ch;                                               // engine being served
  reg [2:0]  slot;                                             // 0: read status, 1..4: serve engine 1 then engine 0
  reg [31:0] sh;
  reg [5:0]  bits;
  reg [7:0]  cmd, words;
  reg [2:0]  t;
  reg        dummy, skew;
  wire       rd = cmd[7];
  wire [2:0] half = rd ? 3'd2 : 3'd1;                          // clocks per half period, minus one

  wire       sch  = slot == 3'd1 | slot == 3'd2;
  wire [2:0] txlev = sch ? st1[10:8]  : st1[2:0];
  wire [2:0] rxlev = sch ? st1[14:12] : st1[6:4];
  wire [2:0] room  = 3'd4 - txlev;
  wire [AW:0] txleft = txl[sch] - txi[sch], rxleft = rxl[sch] - rxi[sch];
  wire [2:0] ntx = !txb[sch] ? 3'd0 : txleft < {{(AW-2){1'b0}}, room}  ? txleft[2:0] : room;
  wire [2:0] nrx = !rxb[sch] ? 3'd0 : rxleft < {{(AW-2){1'b0}}, rxlev} ? rxleft[2:0] : rxlev;
  wire       is_tx = slot[0];
  wire [2:0] nsv = is_tx ? ntx : nrx;
  wire       txlast = txi[ch] == txl[ch] - 1'b1;
  wire [31:0] half16 = {2{txi[ch][0] ? mem_dout[15:0] : mem_dout[31:16]}};
  wire [31:0] txw = txc[ch][1] ? half16 : mem_dout;
  integer k;

  always @(posedge clk)
    if (!rst_n) begin
      ctrl <= 0; freq <= 0; faddr <= 0; fcmd <= 0; fn <= 0; st0 <= 0; st1 <= 0; err <= 0; txb <= 0; rxb <= 0; cyc <= 0;
      st <= IDLE; kind <= USER; ch <= 0; slot <= 0; sh <= 0; bits <= 0; cmd <= 0; words <= 0; t <= 0; dummy <= 0; skew <= 0;
      sck <= 0; cs_n <= 1; mosi <= 0; mem_we <= 0; mem_addr <= 0; mem_din <= 0; sent <= 0; sent_word <= 0;
      for (k = 0; k < 2; k = k + 1) begin txa[k] <= 0; rxa[k] <= 0; txl[k] <= 0; rxl[k] <= 0; txi[k] <= 0; rxi[k] <= 0; txc[k] <= 0; txn[k] <= 0; rxn[k] <= 0; end
    end else begin
      cyc <= cyc + 1'b1; mem_we <= 0; sent <= 0; t <= t + 1'b1;
      case (st)
        IDLE: begin
          t <= 0; dummy <= 0; bits <= 6'd8;
          if (slot == 0) begin
            if (freq) begin kind <= USER; cmd <= fcmd; words <= fn; sh <= {fcmd, 24'd0}; cs_n <= 0; st <= SETUP; end
            else if (|{txb, rxb}) begin kind <= STAT; cmd <= 8'h90; words <= 8'd2; sh <= 32'h90000000; cs_n <= 0; st <= SETUP; end
          end else begin
            ch <= sch;
            if (nsv != 0) begin
              kind <= is_tx ? SEND : RECV; cmd <= {is_tx ? 4'h6 : 4'h8, 3'd0, sch}; words <= {5'd0, nsv};
              sh <= {is_tx ? 4'h6 : 4'h8, 3'd0, sch, 24'd0}; cs_n <= 0; st <= SETUP;
            end else slot <= slot == 3'd4 ? 3'd0 : slot + 1'b1;
          end
        end
        SETUP: if (t == 3'd3) begin t <= 0; mosi <= sh[31]; st <= LOW; end
        LOW:   if (t == half) begin t <= 0; sck <= 1; sh <= {sh[30:0], miso}; bits <= bits - 1'b1; st <= HIGH; end
        HIGH:  if (t == half) begin t <= 0; sck <= 0; mosi <= sh[31]; st <= bits != 0 ? LOW : NEXT; end
        NEXT: begin                                            // between bytes and words SCK simply stays low
          t <= 0; mosi <= 0;
          if (rd && !dummy) begin dummy <= 1; bits <= 6'd8; sh <= 0; st <= LOW; skew <= 0; end
          else if (rd && skew) st <= STORE;
          else if (words == 0) st <= TAIL;
          else if (rd) begin bits <= 6'd32; skew <= 1; st <= LOW; end
          else begin
            mem_addr <= kind == USER ? faddr : txa[ch] + (txc[ch][1] ? txi[ch][AW:1] : txi[ch][AW-1:0]);
            st <= FETCH;
          end
        end
        FETCH: if (t == 3'd3) begin
          t <= 0; bits <= 6'd32; words <= words - 1'b1; st <= LOW;
          sh <= kind == USER ? mem_dout : txw; mosi <= kind == USER ? mem_dout[31] : txw[31];
          if (kind == USER) faddr <= faddr + 1'b1;
          else begin
            sent <= ch; sent_word <= txw; txn[ch] <= txn[ch] + 1'b1;
            txi[ch] <= txlast ? {(AW+1){1'b0}} : txi[ch] + 1'b1;
            if (txlast && !txc[ch][0]) txb[ch] <= 0;
          end
        end
        STORE: begin                                           // a received word is in sh
          t <= 0; skew <= 0; words <= words - 1'b1; st <= NEXT; mem_din <= sh;
          case (kind)
            USER: begin mem_we <= 1; mem_addr <= faddr; faddr <= faddr + 1'b1; end
            STAT: if (words == 8'd2) begin st0 <= sh; err <= err | {sh[13:12], sh[9:8]}; end else st1 <= sh;
            default: begin
              mem_we <= 1; mem_addr <= rxa[ch] + rxi[ch][AW-1:0]; rxi[ch] <= rxi[ch] + 1'b1; rxn[ch] <= rxn[ch] + 1'b1;
              if (rxi[ch] == rxl[ch] - 1'b1) rxb[ch] <= 0;
            end
          endcase
        end
        TAIL: if (t == 3'd3) begin t <= 0; cs_n <= 1; st <= GAP; end
        GAP:  if (t == 3'd3) begin
          st <= IDLE;
          if (kind == USER) freq <= 0;
          else slot <= slot == 3'd4 ? 3'd0 : slot + 1'b1;
        end
        default: st <= IDLE;
      endcase
      if (reg_we) case (reg_addr)
        5'd1: ctrl <= reg_din[2:0];
        5'd2: faddr <= reg_din[AW-1:0];
        5'd3: begin fcmd <= reg_din[7:0]; fn <= reg_din[15:8]; freq <= 1; end
        5'd4: err <= 0;
        default: if (reg_addr[4:3] == 2'd1 || reg_addr[4:3] == 2'd2) case (reg_addr[2:0])
          3'd0: txa[reg_addr[4]] <= reg_din[AW-1:0];
          3'd1: txl[reg_addr[4]] <= reg_din[AW:0];
          3'd2: txc[reg_addr[4]] <= reg_din[1:0];
          3'd3: rxa[reg_addr[4]] <= reg_din[AW-1:0];
          3'd4: rxl[reg_addr[4]] <= reg_din[AW:0];
          3'd5: begin
            if (reg_din[0]) begin txb[reg_addr[4]] <= 1; txi[reg_addr[4]] <= 0; txn[reg_addr[4]] <= 0; end
            if (reg_din[1]) begin rxb[reg_addr[4]] <= 1; rxi[reg_addr[4]] <= 0; rxn[reg_addr[4]] <= 0; end
            if (reg_din[2]) txb[reg_addr[4]] <= 0;
            if (reg_din[3]) rxb[reg_addr[4]] <= 0;
          end
          default: ;
        endcase
      endcase
    end

  always @(posedge clk)
    case (reg_addr)
      5'd0: reg_dout <= 32'h4C4D5A31;                          // "LMZ1"
      5'd1: reg_dout <= {29'd0, ctrl};
      5'd2: reg_dout <= {{(32-AW){1'b0}}, faddr};
      5'd4: reg_dout <= {16'd0, 2'd0, err[3:2], 2'd0, err[1:0], 3'd0, rxb[1], txb[1], rxb[0], txb[0], freq};
      5'd5: reg_dout <= st0;
      5'd6: reg_dout <= st1;
      5'd7: reg_dout <= cyc;
      5'd14, 5'd22: reg_dout <= txn[reg_addr[4]];
      5'd15, 5'd23: reg_dout <= rxn[reg_addr[4]];
      default: reg_dout <= 0;
    endcase
endmodule
`default_nettype wire
