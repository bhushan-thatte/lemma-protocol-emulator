// The engine implements the instruction set: for every program, configuration, register value, pin input, FIFO state and
// host start or stop, each clock does what this file says. No program is fixed; the memory holds any 64 words.
// The step below is written from docs/info.md in plain arithmetic, not from the RTL's shared shifters and adders.
`default_nettype none
module isa (
    input wire clk, input wire en, restart, cfg_we, input wire [2:0] cfg_addr, input wire [31:0] cfg_data,
    input wire [12:0] pads, input wire [7:0] irq, input wire [31:0] tx_head, input wire tx_empty, rx_full, input wire [5:0] any);
  reg up = 0; always @(posedge clk) up <= 1;        // reset on the first clock, never again
  wire [15:0] pins = {3'd0, pads};
  // ---- any program, fixed while we look
  (* anyconst *) reg [1279:0] mem;
  function [19:0] word(input [5:0] k); word = mem[k * 20 +: 20]; endfunction
  wire [5:0] a0, a1; wire [7:0] is, ic; wire [15:0] om, ov, dm, dv; wire tx_pop, rx_push, st; wire [31:0] rx_data;
  lemma_engine e (.clk(clk), .rst_n(up), .en(en), .restart(restart), .cfg_we(cfg_we), .cfg_addr(cfg_addr), .cfg_data(cfg_data),
    .fetch_a0(a0), .fetch_a1(a1), .fetch_d0(word(a0)), .fetch_d1(word(a1)), .pins_in(pins), .irq(irq), .irq_set(is), .irq_clr(ic),
    .out_m(om), .out_v(ov), .dir_m(dm), .dir_v(dv), .tx_head(tx_head), .tx_empty(tx_empty), .rx_full(rx_full),
    .tx_pop(tx_pop), .rx_push(rx_push), .rx_data(rx_data), .stalled(st));
  // ---- read-only views of the engine. hw.py connects u_*; v_* adds 0, because a plain alias would lose the connection
  wire [5:0] u_pc, v_pc; assign v_pc = u_pc + 6'd0;
  wire [5:0] u_seq, v_seq; assign v_seq = u_seq + 6'd0;
  wire [5:0] u_tgt, v_tgt; assign v_tgt = u_tgt + 6'd0;
  wire [5:0] u_icnt, v_icnt; assign v_icnt = u_icnt + 6'd0;
  wire [5:0] u_ocnt, v_ocnt; assign v_ocnt = u_ocnt + 6'd0;
  wire [19:0] u_ir, v_ir; assign v_ir = u_ir + 20'd0;
  wire [0:0] u_bub, v_bub; assign v_bub = u_bub + 1'd0;
  wire [0:0] u_dz, v_dz; assign v_dz = u_dz + 1'd0;
  wire [0:0] u_irqwait, v_irqwait; assign v_irqwait = u_irqwait + 1'd0;
  wire [1:0] u_wake, v_wake; assign v_wake = u_wake + 2'd0;
  wire [4:0] u_delay, v_delay; assign v_delay = u_delay + 5'd0;
  wire [31:0] u_x, v_x; assign v_x = u_x + 32'd0;
  wire [31:0] u_y, v_y; assign v_y = u_y + 32'd0;
  wire [31:0] u_isr, v_isr; assign v_isr = u_isr + 32'd0;
  wire [31:0] u_osr, v_osr; assign v_osr = u_osr + 32'd0;
  wire [31:0] u_crc, v_crc; assign v_crc = u_crc + 32'd0;
  wire [31:0] u_timer, v_timer; assign v_timer = u_timer + 32'd0;
  wire [15:0] u_divc, v_divc; assign v_divc = u_divc + 16'd0;
  wire [15:0] u_fval, v_fval; assign v_fval = u_fval + 16'd0;
  wire [3:0] u_fbase, v_fbase; assign v_fbase = u_fbase + 4'd0;
  wire [3:0] u_fcnt, v_fcnt; assign v_fcnt = u_fcnt + 4'd0;
  // ---- configuration, as the register table describes it
  reg [15:0] div; reg [5:0] wbot, wtop, start; reg [3:0] obase, ocount, sbase, sdbase, ibase, jpin; reg [2:0] scount, sdcount;
  reg sdopt, sddir, oright, iright, apull, apush, crcout, crcin; reg [4:0] pthr, uthr; reg [31:0] poly;
  always @(posedge clk)
    if (!up) begin
      div <= 0; wbot <= 0; wtop <= 63; start <= 0; obase <= 0; ocount <= 1; sbase <= 0; scount <= 1; sdbase <= 0; sdcount <= 0; ibase <= 0;
      jpin <= 0; sdopt <= 0; sddir <= 0; oright <= 1; iright <= 1; apull <= 0; apush <= 0; crcout <= 0; crcin <= 0; pthr <= 0; uthr <= 0; poly <= 0;
    end else if (cfg_we) begin
      if (cfg_addr == 0) div <= cfg_data[15:0];
      if (cfg_addr == 1) {start, wtop, wbot} <= {cfg_data[21:16], cfg_data[13:8], cfg_data[5:0]};
      if (cfg_addr == 2) {ibase, sddir, sdopt, sdcount, sdbase, scount, sbase, ocount, obase} <= {cfg_data[31:28], cfg_data[24:16], cfg_data[14:0]};
      if (cfg_addr == 3) {crcin, crcout, apush, apull, iright, oright, uthr, pthr, jpin} <= {cfg_data[21:16], cfg_data[13:0]};
      if (cfg_addr == 4) poly <= cfg_data;
    end
  wire [5:0] pull_at = pthr == 0 ? 6'd32 : {1'b0, pthr}, push_at = uthr == 0 ? 6'd32 : {1'b0, uthr};

  wire [31:0] c_poly; wire [0:0] c_crc_in; wire [0:0] c_crc_out; wire [0:0] c_autopush; wire [0:0] c_autopull; wire [0:0] c_in_right; wire [0:0] c_out_right; wire [4:0] c_push_thr; wire [4:0] c_pull_thr; wire [3:0] c_jmp_pin; wire [3:0] c_in_base; wire [0:0] c_side_dir; wire [0:0] c_side_opt; wire [2:0] c_side_count; wire [3:0] c_side_base; wire [2:0] c_set_count; wire [3:0] c_set_base; wire [3:0] c_out_count; wire [3:0] c_out_base; wire [5:0] c_start; wire [5:0] c_wrap_top; wire [5:0] c_wrap_bot; wire [15:0] c_div;
  wire c_ok = c_poly == poly && c_crc_in == crcin && c_crc_out == crcout && c_autopush == apush && c_autopull == apull && c_in_right == iright && c_out_right == oright && c_push_thr == uthr && c_pull_thr == pthr && c_jmp_pin == jpin && c_in_base == ibase && c_side_dir == sddir && c_side_opt == sdopt && c_side_count == sdcount && c_side_base == sdbase && c_set_count == scount && c_set_base == sbase && c_out_count == ocount && c_out_base == obase && c_start == start && c_wrap_top == wtop && c_wrap_bot == wbot && c_div == div;

  // ================= ONE CLOCK OF THE INSTRUCTION SET =================
  // Architectural state after this clock (n*) from the state before it
  reg [31:0] nx, ny, nisr, nosr, ncrc, ntimer, src, d, mv; reg [5:0] npc, nicnt, nocnt; reg [4:0] ndelay; reg nbub, nwait, nst; reg [15:0] ndivc;
  reg [1:0] nwake; reg [7:0] xis, xic; reg [15:0] xom, xov, xdm, xdv, field; reg xpop, xpush; reg [31:0] xdata;
  reg stall, jumped, popins, podirs; reg [3:0] base, cnt; reg [63:0] t; reg [5:0] nn; reg [4:0] sv; reg [15:0] rot; reg side, cond;
  wire [19:0] w = word(v_pc);
  wire [2:0] op = w[19:17]; wire [4:0] sd = w[16:12]; wire [11:0] f = w[11:0];
  wire [2:0] sdbits = sdcount + {2'd0, sdopt};
  wire tick = en && v_wake == 0 && v_divc == 0;     // also on the clock of a restart: its effects happen, its results are dropped
  wire exec = tick && v_delay == 0 && !v_bub;
  integer i;
  function [31:0] crcstep(input [31:0] c, input b); crcstep = (c >> 1) ^ ((c[0] ^ b) ? poly : 32'd0); endfunction
  always @* begin
    {nx, ny, nisr, nosr, ncrc, ntimer} = {v_x, v_y, v_isr, v_osr, v_crc, v_timer};
    npc = v_pc; nicnt = v_icnt; nocnt = v_ocnt; ndelay = v_delay; nbub = v_bub; nwait = v_irqwait; nst = st; ndivc = v_divc; nwake = v_wake;
    xis = 0; xic = 0; xom = 0; xov = 0; xdm = 0; xdv = 0; xpop = 0; xpush = 0; xdata = v_isr;
    stall = 0; jumped = 0; popins = 0; podirs = 0; base = obase; cnt = ocount; field = 0; d = 0; t = 0; cond = 0; sv = 0; side = 0;
    for (i = 0; i < 16; i = i + 1) rot[i] = pins[(i + ibase) % 16];
    nn = f[4:0] == 0 ? 6'd32 : {1'b0, f[4:0]};
    case (op == 5 ? f[3:0] : f[8:5]) 0: src = rot; 1: src = v_x; 2: src = v_y; 4: src = v_isr; 5: src = v_osr; 6: src = v_timer; 7: src = v_crc; default: src = 0; endcase
    mv = src; if (f[5:4] == 1) mv = ~src; if (f[5:4] == 2) for (i = 0; i < 32; i = i + 1) mv[i] = src[31 - i];
    if (tick) begin
      ntimer = v_timer + 1; ndivc = div == 0 ? 16'd0 : div - 16'd1;
      if (v_delay != 0) ndelay = v_delay - 5'd1;
      else if (v_bub) nbub = 0;                                   // the extra tick after a computed jump
      else begin
        case (op)
          0: begin                                                // jmp
            case (f[11:6]) 0: cond = 1; 1: cond = v_x == 0; 2: cond = v_x != 0; 3: cond = v_y == 0; 4: cond = v_y != 0; 5: cond = v_x != v_y;
              6: cond = pins[jpin]; 7: cond = v_ocnt < pull_at; 8: cond = oright ? v_osr[0] : v_osr[31]; 9: cond = !tx_empty; default: cond = 0; endcase
            if (f[11:6] == 2) nx = v_x - 1;
            if (f[11:6] == 4) ny = v_y - 1;
            if (cond) begin jumped = 1; npc = f[5:0]; end
          end
          1: case (f[10:9])                                       // wait
            0: stall = rot[f[3:0]] != f[11];
            1: stall = pins[f[3:0]] != f[11];
            2: begin stall = irq[f[2:0]] != f[11]; if (!stall && f[11]) xic[f[2:0]] = 1; end
            3: begin stall = v_timer < v_y; if (!stall && f[11]) ntimer = v_timer - v_y + 1; end
          endcase
          2: begin                                                // in
            d = src & ~(33'h1FFFFFFFF << nn);
            t = iright ? {d, v_isr} >> nn : ({32'd0, v_isr} << nn) | {32'd0, d};
            if (apush && v_icnt + {1'b0, nn} >= {1'b0, push_at}) begin
              if (rx_full) stall = 1; else begin xpush = 1; xdata = t[31:0]; nisr = 0; nicnt = 0; end
            end else begin nisr = t[31:0]; nicnt = {1'b0, v_icnt} + {1'b0, nn} > 7'd32 ? 6'd32 : v_icnt + nn; end
            if (!stall && nn == 1 && crcin) ncrc = crcstep(v_crc, src[0]);
          end
          3: if (apull && v_ocnt >= pull_at) stall = 1;           // out
             else begin
            t = oright ? {32'd0, v_osr} >> nn : {32'd0, v_osr} << nn;
            d = oright ? v_osr & ~(33'h1FFFFFFFF << nn) : t[63:32];
            nosr = t[31:0]; nocnt = {1'b0, v_ocnt} + {1'b0, nn} > 7'd32 ? 6'd32 : v_ocnt + nn;
            if (nn == 1 && (crcout || f[8:5] == 7)) ncrc = crcstep(v_crc, d[0]);
            field = d[15:0];
            case (f[8:5]) 0: popins = 1; 1: nx = d; 2: ny = d; 4: begin nisr = d; nicnt = nn; end 8: podirs = 1; 9: begin npc = d[5:0]; nbub = 1; jumped = 1; end default: ; endcase
          end
          4: if (f[11]) begin                                     // pull
              if (f[10] && v_ocnt < pull_at) ;
              else if (!tx_empty) begin xpop = 1; nosr = tx_head; nocnt = 0; end
              else if (f[9]) stall = 1;
              else begin nosr = v_x; nocnt = 0; end
            end else begin                                        // push
              if (f[10] && v_icnt < push_at) ;
              else if (rx_full && f[9]) stall = 1;
              else begin xpush = !rx_full; nisr = 0; nicnt = 0; end
            end
          5: begin                                                // mov
            field = mv[15:0];
            case (f[11:8]) 0: popins = 1; 1: nx = mv; 2: ny = mv; 4: begin nisr = mv; nicnt = 0; end 5: begin nosr = mv; nocnt = 0; end
              6: ntimer = mv; 7: ncrc = mv; 8: podirs = 1; 9: begin npc = mv[5:0]; nbub = 1; jumped = 1; end default: ; endcase
          end
          6: case (f[11:10])                                      // irq
            0: xis[f[2:0]] = 1;
            1: xic[f[2:0]] = 1;
            2: if (!v_irqwait) begin xis[f[2:0]] = 1; nwait = 1; stall = 1; end else if (irq[f[2:0]]) stall = 1; else nwait = 0;
            3: ;
          endcase
          7: begin                                                // set
            field = {11'd0, f[4:0]}; base = sbase; cnt = {1'b0, scount};
            case (f[8:5]) 0: popins = 1; 1: nx = {27'd0, f[4:0]}; 2: ny = {27'd0, f[4:0]}; 8: podirs = 1; default: ; endcase
          end
        endcase
        // pins: a field of `cnt` bits from `base` upward, wrapping at 16; then side-set, which wins
        for (i = 0; i < 16; i = i + 1) begin
          if (((i - base) & 15) < cnt) begin xom[i] = popins; xdm[i] = podirs; xov[i] = field[(i - base) & 15]; xdv[i] = field[(i - base) & 15]; end
        end
        side = sdcount != 0 && (!sdopt || sd[4]); sv = sd >> (5 - sdbits);
        for (i = 0; i < 16; i = i + 1) if (side && ((i - sdbase) & 15) < sdcount) begin
          if (sddir) begin xdm[i] = 1; xdv[i] = sv[(i - sdbase) & 7]; end else begin xom[i] = 1; xov[i] = sv[(i - sdbase) & 7]; end
        end
        nst = stall;
        if (!stall) begin
          ndelay = sd & (5'd31 >> sdbits);
          if (!jumped) npc = v_pc == wtop ? wbot : v_pc + 6'd1;
        end
      end
      if (apull && nocnt >= pull_at && !tx_empty) begin xpop = 1; nosr = tx_head; nocnt = 0; end     // autopull, on every tick
    end else if (en && v_wake == 0) ndivc = v_divc - 16'd1;
    if (v_wake != 0) nwake = v_wake - 2'd1;                       // two clocks from a start to the first tick
    if (!en) nwake = 2;
    if (restart) begin
      npc = start; {nx, ny, nisr, nosr, ncrc, ntimer} = 0; nicnt = 0; nocnt = 32; ndelay = 0; nbub = 0; nwait = 0; nst = 0; ndivc = 0; nwake = 2;
    end
  end
  // ---- what the engine should hold one clock later
  reg [31:0] rx_, ry_, risr_, rosr_, rcrc_, rtimer_; reg [5:0] rpc_, ricnt_, rocnt_; reg [4:0] rdelay_; reg rbub_, rwait_, rst_; reg [15:0] rdivc_; reg [1:0] rwake_;
  reg chk = 0;
  always @(posedge clk) begin
    chk <= up; {rx_, ry_, risr_, rosr_, rcrc_, rtimer_} <= {nx, ny, nisr, nosr, ncrc, ntimer};
    rpc_ <= npc; ricnt_ <= nicnt; rocnt_ <= nocnt; rdelay_ <= ndelay; rbub_ <= nbub; rwait_ <= nwait; rst_ <= nst; rdivc_ <= ndivc; rwake_ <= nwake;
  end
  wire [5:0] nextpc = v_pc == wtop ? wbot : v_pc + 6'd1;
  always @* begin
    assume (!cfg_we || !en);                        // the host changes settings only while the engine is stopped
    assume (sdcount + {1'b0, sdopt} <= 5);          // side-set fits its five bits (the assembler checks this)
    // state after each clock
    r_pc:    assert (!chk || v_pc == rpc_);
    r_x:     assert (!chk || v_x == rx_);
    r_y:     assert (!chk || v_y == ry_);
    r_isr:   assert (!chk || v_isr == risr_);
    r_osr:   assert (!chk || v_osr == rosr_);
    r_icnt:  assert (!chk || v_icnt == ricnt_);
    r_ocnt:  assert (!chk || v_ocnt == rocnt_);
    r_crc:   assert (!chk || v_crc == rcrc_);
    r_timer: assert (!chk || v_timer == rtimer_);
    r_delay: assert (!chk || v_delay == rdelay_);
    r_bub:   assert (!chk || v_bub == rbub_);
    r_wait:  assert (!chk || v_irqwait == rwait_);
    r_stall: assert (!chk || st == rst_);
    r_divc:  assert (!chk || v_divc == rdivc_);
    r_wake:  assert (!chk || v_wake == rwake_);
    // effects during each clock
    r_irq:   assert (!up || (is == xis && ic == xic));
    // stepping stones for the solver: the same value goes to the same field of pins
    i_field: assert (!(up && exec && (popins || podirs) && !(op == 3 && stall)) || (v_fval == field && v_fbase == base && v_fcnt == cnt));
    r_outm:  assert (!up || om == xom);
    r_dirm:  assert (!up || dm == xdm);
    r_out:   assert (!up || (ov & xom) == (xov & xom));
    r_dir:   assert (!up || (dv & xdm) == (xdv & xdm));
    r_pop:   assert (!up || tx_pop == xpop);
    r_push:  assert (!up || (rx_push == xpush && (!rx_push || rx_data == xdata)));
    // hints: what the registers that exist only for speed hold
    i_cfg:   assert (!up || c_ok);
    i_cnt:   assert (!up || (v_icnt <= 32 && v_ocnt <= 32 && v_wake <= 2));
    i_ir:    assert (!up || v_wake == 2 || v_bub || v_ir == word(v_pc));
    i_seq:   assert (!up || !en || v_wake == 2 || v_bub || v_seq == nextpc);
    i_tgt2:  assert (!up || !(v_wake == 2 || (v_wake == 0 && v_bub)) || v_tgt == v_pc);
    i_tgt0:  assert (!up || v_wake != 0 || v_bub || v_tgt == v_ir[5:0]);
    i_dz:    assert (!up || v_dz == (v_wake == 0 && v_divc == 0));
  end
`ifdef COVER
  always @* c_run: cover (up && exec && op == 5 && f[11:8] == 1 && v_pc == 40 && !stall && v_y == 3);   // a real program gets this far
`endif
endmodule
