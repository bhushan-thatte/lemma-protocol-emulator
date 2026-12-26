// Lemma engine: one instruction per tick. Outside a tick no register here changes, except the
// clock divider itself. tools/sim.py is the reference for every behaviour in this file.
`default_nettype none
module lemma_engine (
    input  wire        clk, rst_n,
    input  wire        en, restart,
    input  wire        cfg_we,
    input  wire [2:0]  cfg_addr,
    input  wire [31:0] cfg_data,
    output wire [5:0]  fetch_a0, fetch_a1,  // next in sequence; jump target, computed jump or start
    input  wire [19:0] fetch_d0, fetch_d1,
    input  wire [15:0] pins_in,      // synchronized; bits 13-15 are 0
    input  wire [7:0]  irq,
    output reg  [7:0]  irq_set, irq_clr,
    output reg  [15:0] out_m, out_v, // pin value write: mask, value
    output reg  [15:0] dir_m, dir_v, // pin direction write
    input  wire [31:0] tx_head,
    input  wire        tx_empty, rx_full,
    output reg         tx_pop, rx_push,
    output wire [31:0] rx_data,
    output reg         stalled
);
  localparam JMP = 3'd0, WAIT = 3'd1, IN = 3'd2, OUT = 3'd3, PP = 3'd4, MOV = 3'd5, IRQ = 3'd6, SET = 3'd7;

  // ---- configuration (written only while the engine is stopped)
  reg [15:0] div;
  reg [5:0]  wrap_bot, wrap_top, start;
  reg [3:0]  out_base, out_count, set_base, side_base, in_base, jmp_pin;
  reg [2:0]  set_count, side_count;
  reg        side_opt, side_dir, out_right, in_right, autopull, autopush, crc_out, crc_in;
  reg [4:0]  pull_thr, push_thr;     // 0 means 32
  reg [31:0] poly;
  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      div <= 0; wrap_bot <= 0; wrap_top <= 6'd63; start <= 0;
      out_base <= 0; out_count <= 1; set_base <= 0; set_count <= 1;
      side_base <= 0; side_count <= 0; side_opt <= 0; side_dir <= 0; in_base <= 0;
      jmp_pin <= 0; pull_thr <= 0; push_thr <= 0; out_right <= 1; in_right <= 1;
      autopull <= 0; autopush <= 0; crc_out <= 0; crc_in <= 0; poly <= 0;
    end else if (cfg_we) case (cfg_addr)
      3'd0: div <= cfg_data[15:0];
      3'd1: begin wrap_bot <= cfg_data[5:0]; wrap_top <= cfg_data[13:8]; start <= cfg_data[21:16]; end
      3'd2: begin
        out_base <= cfg_data[3:0]; out_count <= cfg_data[7:4]; set_base <= cfg_data[11:8]; set_count <= cfg_data[14:12];
        side_base <= cfg_data[19:16]; side_count <= cfg_data[22:20]; side_opt <= cfg_data[23]; side_dir <= cfg_data[24];
        in_base <= cfg_data[31:28];
      end
      3'd3: begin
        jmp_pin <= cfg_data[3:0]; pull_thr <= cfg_data[8:4]; push_thr <= cfg_data[13:9];
        out_right <= cfg_data[16]; in_right <= cfg_data[17]; autopull <= cfg_data[18]; autopush <= cfg_data[19];
        crc_out <= cfg_data[20]; crc_in <= cfg_data[21];
      end
      3'd4: poly <= cfg_data;
      default: ;
    endcase

  // ---- architectural state. `ir` is fetched one tick ahead, so fetch and execute never share a clock.
  reg [5:0]  pc;                     // address of ir
  reg [19:0] ir;
  reg        bub;                    // ir is not valid yet: spend a tick fetching pc
  // Both addresses the next fetch may use, each kept ready in its own register so that a fetch starts from a flop.
  reg [5:0]  seq;                    // the address after pc
  reg [5:0]  tgt;                    // the jump target in ir, or pc while bub or stopped
  reg [1:0]  wake;                   // after a start: 2 = fetch ir from tgt, 1 = set tgt from ir, 0 = running
  reg [31:0] x, y, isr, osr, crc, timer;
  reg [5:0]  icnt, ocnt;             // 0..32
  reg [4:0]  delay;
  reg        irqwait;
  reg [15:0] divc;
  reg        dz;                     // running and divc == 0, kept ready because every path starts from the tick
  wire tick = en & dz;

  wire go = (delay == 5'd0) & ~bub;  // this tick executes ir
  // Successors of both addresses being fetched. Wrap settings are therefore read one step ahead:
  // change them only while the engine is stopped.
  wire [5:0] seq_a0 = fetch_a0 == wrap_top ? wrap_bot : fetch_a0 + 6'd1;
  wire [5:0] seq_a1 = fetch_a1 == wrap_top ? wrap_bot : fetch_a1 + 6'd1;
  assign fetch_a0 = seq;
  assign fetch_a1 = tgt;

  // ---- helpers
  function [31:0] ror32(input [31:0] v, input [4:0] n);
    /* verilator lint_off UNUSEDSIGNAL */ reg [63:0] t; /* verilator lint_on UNUSEDSIGNAL */
    begin t = {v, v} >> n; ror32 = t[31:0]; end
  endfunction
  function [15:0] rol16(input [15:0] v, input [3:0] n);
    /* verilator lint_off UNUSEDSIGNAL */ reg [31:0] t; /* verilator lint_on UNUSEDSIGNAL */
    begin t = {v, v} << n; rol16 = t[31:16]; end
  endfunction
  function [31:0] rev32(input [31:0] v);
    integer i;
    for (i = 0; i < 32; i = i + 1) rev32[i] = v[31 - i];
  endfunction
  function [15:0] low16(input [3:0] n); low16 = ~(16'hFFFF << n); endfunction

  // ---- decode
  wire [2:0]  op = ir[19:17];
  wire [4:0]  sd = ir[16:12];
  wire [11:0] a  = ir[11:0];
  wire [2:0]  sbits = side_count + {2'b0, side_opt};
  wire [4:0]  dly   = sd & (5'd31 >> sbits);
  wire [4:0]  sval  = sd >> (3'd5 - sbits);
  wire        side  = (side_count != 0) & (~side_opt | sd[4]);
  wire [5:0]  n     = {a[4:0] == 5'd0, a[4:0]};
  wire [31:0] nmask = ~(32'hFFFF_FFFF << n);
  wire [5:0]  othr  = {pull_thr == 5'd0, pull_thr};
  wire [5:0]  ithr  = {push_thr == 5'd0, push_thr};
  wire        osr_empty = ocnt >= othr;

  // ---- operand read
  wire [15:0] pins_rot = rol16(pins_in, 4'd0 - in_base);
  reg  [31:0] src;
  always @* case (op == IN ? a[8:5] : a[3:0])
    4'd0: src = {16'd0, pins_rot};
    4'd1: src = x;
    4'd2: src = y;
    4'd4: src = isr;
    4'd5: src = osr;
    4'd6: src = timer;
    4'd7: src = crc;
    default: src = 32'd0;
  endcase

  // ---- shifters: one 32-bit rotator each
  wire [4:0]  oamt = out_right ? n[4:0] : 5'd0 - n[4:0];
  wire [31:0] orot = ror32(osr, oamt);
  wire [31:0] odat = (out_right ? osr : orot) & nmask;
  wire [31:0] osr_sh = orot & (out_right ? (32'hFFFF_FFFF >> n) : ~nmask);
  wire [31:0] imix = (isr & ~nmask) | (src & nmask);
  wire [31:0] irot = ror32(in_right ? imix : isr, in_right ? n[4:0] : 5'd0 - n[4:0]);
  wire [31:0] isr_sh = in_right ? irot : (irot & ~nmask) | (src & nmask);
  wire [6:0]  isum = {1'b0, icnt} + {1'b0, n};
  wire [6:0]  osum = {1'b0, ocnt} + {1'b0, n};
  wire [5:0]  icnt_sh = isum > 7'd32 ? 6'd32 : isum[5:0];
  wire [5:0]  ocnt_sh = osum > 7'd32 ? 6'd32 : osum[5:0];

  // ---- arithmetic
  wire        early;                                   // timer < y
  wire [31:0] timer_re, timer_dn;
  lemma_sub1 since (.a(timer), .b(y), .diff1(timer_re), .lt(early));
  wire        reload = (op == WAIT) & (a[10:9] == 2'd3) & a[11] & ~early & go;
  wire [31:0] timer_inc = reload ? timer_re : ~timer_dn;     // ~(~t - 1) = t + 1
  /* verilator lint_off PINCONNECTEMPTY */
  lemma_dec up (.v(~timer), .dec(timer_dn), .nz());
  /* verilator lint_on PINCONNECTEMPTY */
  wire [31:0] dec; wire nonzero;
  lemma_dec down (.v(a[7] ? x : y), .dec(dec), .nz(nonzero));   // x-- is condition 2, y-- is condition 4
  wire        crc_bit = op == IN ? src[0] : (out_right ? osr[0] : osr[31]);
  wire [31:0] crc_sh = {1'b0, crc[31:1]} ^ (crc[0] ^ crc_bit ? poly : 32'd0);
  wire [31:0] mval = a[5:4] == 2'd1 ? ~src : a[5:4] == 2'd2 ? rev32(src) : src;
  wire [31:0] isr_push = op == IN ? isr_sh : isr;
  assign rx_data = isr_push;

  // ---- next state
  reg [31:0] x_n, y_n, isr_n, osr_n, crc_n, timer_n;
  reg [5:0]  icnt_n, ocnt_n, pc_n;
  reg        irqwait_n, stall, taken, comp, wbit, op_out, op_dir;
  reg [15:0] fval;
  reg [3:0]  fbase, fcnt;
  wire [15:0] fm = rol16(low16(fcnt), fbase);
  wire [15:0] fv = rol16(fval & low16(fcnt), fbase);
  wire [15:0] sm = rol16(low16({1'b0, side_count}), side_base);
  wire [15:0] sv = rol16({11'd0, sval} & low16({1'b0, side_count}), side_base);
  always @* begin
    x_n = x; y_n = y; isr_n = isr; osr_n = osr; crc_n = crc; timer_n = timer_inc;
    icnt_n = icnt; ocnt_n = ocnt; irqwait_n = irqwait;
    pc_n = seq; comp = 0;
    stall = 0; taken = 0; wbit = 0; tx_pop = 0; rx_push = 0; irq_set = 0; irq_clr = 0;
    op_out = 0; op_dir = 0; fval = odat[15:0]; fbase = out_base; fcnt = out_count;
    out_m = 0; out_v = 0; dir_m = 0; dir_v = 0;
    if (go) case (op)
      JMP: begin
        case (a[9:6])
          4'd0: taken = 1;
          4'd1: taken = x == 0;
          4'd2: begin taken = nonzero; x_n = dec; end
          4'd3: taken = y == 0;
          4'd4: begin taken = nonzero; y_n = dec; end
          4'd5: taken = x != y;
          4'd6: taken = pins_in[jmp_pin];
          4'd7: taken = ~osr_empty;
          4'd8: taken = out_right ? osr[0] : osr[31];
          4'd9: taken = ~tx_empty;
          default: taken = 0;
        endcase
        if (a[11:10] != 0) begin taken = 0; x_n = x; y_n = y; end   // reserved: never taken
        if (taken) pc_n = a[5:0];
      end
      WAIT: begin
        case (a[10:9])
          2'd0: wbit = pins_rot[a[3:0]];
          2'd1: wbit = pins_in[a[3:0]];
          2'd2: wbit = irq[a[2:0]];
          default: wbit = 0;
        endcase
        if (a[10:9] == 2'd3) stall = early;
        else begin
          stall = wbit != a[11];
          if (a[10:9] == 2'd2 && a[11] && !stall) irq_clr = 8'd1 << a[2:0];
        end
      end
      IN: if (autopush && isum >= {1'b0, ithr}) begin
          if (rx_full) stall = 1;
          else begin
            rx_push = 1; isr_n = 0; icnt_n = 0;
            if (n == 6'd1 && crc_in) crc_n = crc_sh;
          end
        end else begin
          isr_n = isr_sh; icnt_n = icnt_sh;
          if (n == 6'd1 && crc_in) crc_n = crc_sh;
        end
      OUT: if (autopull && osr_empty) stall = 1;
        else begin
          osr_n = osr_sh; ocnt_n = ocnt_sh;
          if (n == 6'd1 && (crc_out || a[8:5] == 4'd7)) crc_n = crc_sh;
          case (a[8:5])
            4'd0: op_out = 1;
            4'd1: x_n = odat;
            4'd2: y_n = odat;
            4'd4: begin isr_n = odat; icnt_n = n; end
            4'd8: op_dir = 1;
            4'd9: begin pc_n = odat[5:0]; comp = 1; end
            default: ;
          endcase
        end
      PP: if (a[11]) begin
          if (!(a[10] && !osr_empty)) begin
            if (!tx_empty) begin tx_pop = 1; osr_n = tx_head; ocnt_n = 0; end
            else if (a[9]) stall = 1;
            else begin osr_n = x; ocnt_n = 0; end
          end
        end else if (!(a[10] && icnt < ithr)) begin
          if (!rx_full) begin rx_push = 1; isr_n = 0; icnt_n = 0; end
          else if (a[9]) stall = 1;
          else begin isr_n = 0; icnt_n = 0; end
        end
      MOV: begin
        fval = mval[15:0];
        case (a[11:8])
          4'd0: op_out = 1;
          4'd1: x_n = mval;
          4'd2: y_n = mval;
          4'd4: begin isr_n = mval; icnt_n = 0; end
          4'd5: begin osr_n = mval; ocnt_n = 0; end
          4'd6: timer_n = mval;
          4'd7: crc_n = mval;
          4'd8: op_dir = 1;
          4'd9: begin pc_n = mval[5:0]; comp = 1; end
          default: ;
        endcase
      end
      IRQ: case (a[11:10])
          2'd0: irq_set = 8'd1 << a[2:0];
          2'd1: irq_clr = 8'd1 << a[2:0];
          2'd2: if (!irqwait) begin irq_set = 8'd1 << a[2:0]; irqwait_n = 1; stall = 1; end
                else if (irq[a[2:0]]) stall = 1;
                else irqwait_n = 0;
          default: ;
        endcase
      SET: begin
        fval = {11'd0, a[4:0]}; fbase = set_base; fcnt = {1'b0, set_count};
        case (a[8:5])
          4'd0: op_out = 1;
          4'd1: x_n = {27'd0, a[4:0]};
          4'd2: y_n = {27'd0, a[4:0]};
          4'd8: op_dir = 1;
          default: ;
        endcase
      end
    endcase
    if (go) begin
      if (op_out) begin out_m = fm; out_v = fv; end
      if (op_dir) begin dir_m = fm; dir_v = fv; end
      if (side && !side_dir) begin out_v = (out_v & ~sm) | sv; out_m = out_m | sm; end   // side-set wins
      if (side &&  side_dir) begin dir_v = (dir_v & ~sm) | sv; dir_m = dir_m | sm; end
    end
    if (autopull && ocnt_n >= othr && !tx_empty) begin tx_pop = 1; osr_n = tx_head; ocnt_n = 0; end
    if (!tick) begin
      tx_pop = 0; rx_push = 0; irq_set = 0; irq_clr = 0; out_m = 0; dir_m = 0;
    end
  end

  always @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      pc <= 0; seq <= 0; tgt <= 0; wake <= 2'd2; ir <= 0; bub <= 0; x <= 0; y <= 0; isr <= 0; osr <= 0; crc <= 0; timer <= 0;
      icnt <= 0; ocnt <= 6'd32; delay <= 0; irqwait <= 0; divc <= 0; dz <= 0; stalled <= 0;
    end else if (restart) begin
      pc <= start; tgt <= start; wake <= 2'd2; bub <= 0; x <= 0; y <= 0; isr <= 0; osr <= 0; crc <= 0; timer <= 0;
      icnt <= 0; ocnt <= 6'd32; delay <= 0; irqwait <= 0; divc <= 0; dz <= 0; stalled <= 0;
    end else if (!en) begin                        // stopped: a start fetches again, so it never runs a stale word
      tgt <= pc; wake <= 2'd2; dz <= 0;
    end else if (wake != 2'd0) begin
      if (wake[1]) begin ir <= fetch_d1; seq <= seq_a1; end
      else begin tgt <= bub ? pc : ir[5:0]; dz <= divc == 16'd0; end
      wake <= {1'b0, wake[1]};
    end else begin
      divc <= tick ? (div == 0 ? 16'd0 : div - 16'd1) : divc - 16'd1;
      dz <= tick ? div[15:1] == 15'd0 : divc == 16'd1;
      if (tick) begin
        x <= x_n; y <= y_n; isr <= isr_n; osr <= osr_n; crc <= crc_n; timer <= timer_n;
        icnt <= icnt_n; ocnt <= ocnt_n; irqwait <= irqwait_n;
        if (delay != 0) delay <= delay - 5'd1;
        else if (bub) begin ir <= fetch_d1; tgt <= fetch_d1[5:0]; seq <= seq_a1; bub <= 0; end
        else begin
          stalled <= stall;
          if (!stall) begin
            pc <= pc_n; delay <= dly; bub <= comp;
            ir <= comp ? 20'd0 : taken ? fetch_d1 : fetch_d0;
            tgt <= comp ? pc_n : taken ? fetch_d1[5:0] : fetch_d0[5:0];
            seq <= taken ? seq_a1 : seq_a0;          // recomputed in the fetch tick after a computed jump
          end
        end
      end
    end
endmodule
