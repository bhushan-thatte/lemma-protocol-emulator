# Host library: everything a microcontroller next to the chip would do, over JTAG. Words are 8-digit hex strings.
set here [file dirname [file normalize [info script]]]
source $here/programs.tcl

# Memory of the board design, in words: the tune, then small buffers.
set TUNE  0
set TUNEW 93184
set TXBUF 93184
set RXBUF 95232
set FBUF  97280
set order {0 0}

# ---- JTAG. A burst is written as one hex string, and which end is the first address is measured, not assumed.
proc run_txn {type addr n data} {
  set ax [lindex [get_hw_axis] 0]
  if {$type eq "write"} {
    set t [create_hw_axi_txn -force lemma_w $ax -type write -address $addr -len $n -data [join $data _]]
  } else { set t [create_hw_axi_txn -force lemma_r $ax -type read -address $addr -len $n] }
  run_hw_axi -quiet $t
  if {$type eq "read"} {
    set s [string map {_ "" " " ""} [get_property DATA $t]]
    if {[string length $s] != 8*$n} { error "JTAG read returned [string length $s] digits for $n words" }
    set r {}
    for {set i 0} {$i < $n} {incr i} { lappend r [string tolower [string range $s [expr {8*$i}] [expr {8*$i+7}]]] }
    return $r
  }
}
proc wr {word data} {
  for {set i 0} {$i < [llength $data]} {incr i 128} {
    set d [lrange $data $i [expr {$i+127}]]
    if {[lindex $::order 0]} { set d [lreverse $d] }
    run_txn write [format %08x [expr {4*($word+$i)}]] [llength $d] $d
  }
}
proc rd {word n} {
  set r {}
  for {set i 0} {$i < $n} {incr i 128} {
    set k [expr {min(128, $n-$i)}]
    set d [run_txn read [format %08x [expr {4*($word+$i)}]] $k {}]
    if {[lindex $::order 1]} { set d [lreverse $d] }
    set r [concat $r $d]
  }
  return $r
}
proc find_order {} {
  set ::order {0 0}
  set p {11111111 22222222 33333333 44444444}
  for {set i 0} {$i < 4} {incr i} { wr [expr {$::FBUF+$i}] [lindex $p $i] }
  set one {}; for {set i 0} {$i < 4} {incr i} { lappend one [lindex [rd [expr {$::FBUF+$i}] 1] 0] }
  if {$one ne $p} { error "JTAG memory test failed: $one" }
  set got [rd $::FBUF 4]
  if {$got eq [lreverse $p]} { lset ::order 1 1 } elseif {$got ne $p} { error "JTAG burst read failed: $got" }
  wr $::FBUF $p
  if {[rd $::FBUF 1] eq "44444444"} { lset ::order 0 1 }
  wr $::FBUF $p
  if {[rd $::FBUF 4] ne $p} { error "JTAG burst write failed" }
}

# ---- registers of the board design
set REG 0x200000
set CHK 0x200020
proc num {h} { return [expr {"0x$h"}] }
proc hex {v} { return [format %08x [expr {$v & 0xffffffff}]] }
proc rset {i args} { set d {}; foreach v $args { lappend d [hex $v] }; wr [expr {$::REG+$i}] $d }
proc rget {i} { return [num [rd [expr {$::REG+$i}] 1]] }
proc wait_until {what cond} {
  for {set i 0} {$i < 2000} {incr i} { if {[uplevel 1 [list expr $cond]]} return; pause 1 }
  error "timed out waiting for $what"
}

# ---- the chip's SPI commands
proc spi_frame {cmd words} { wr $::FBUF $words; rset 2 $::FBUF [expr {$cmd | [llength $words] << 8}]; wait_until "frame" {!([rget 4] & 1)} }
proc spi_read {cmd n} { rset 2 $::FBUF [expr {$cmd | $n << 8}]; wait_until "frame" {!([rget 4] & 1)}; return [rd $::FBUF $n] }
set running 0
proc chip_control {run {restart 0} {flush 0}} { set ::running $run; spi_frame 0x40 [list [hex [expr {$run | $restart << 8 | $flush << 16}]]] }
proc start_engine {e} { chip_control [expr {$::running | 1 << $e}] [expr {1 << $e}] }
proc load_engine {e name} {
  # Stops only engine e; the other one keeps running from its own part of the program memory.
  chip_control [expr {$::running & ~(1 << $e)}] 0 [expr {1 << $e}]
  spi_frame 0x10 $::PROG($name,code)
  spi_frame [expr {0x20 | $e}] $::PROG($name,cfg)
}
proc set_pins {out oe od} { spi_frame 0x30 [list [hex [expr {$od << 24 | $oe << 16 | $out}]]] }
proc dma {e} { return [expr {8 + 8*$e}] }
proc dma_send {e addr n {mode 0}} { rset [dma $e] $addr $n $mode; rset [expr {[dma $e]+5}] 1 }
proc dma_receive {e addr n} { rset [expr {[dma $e]+3}] $addr $n 2 }
proc sending {e} { return [expr {[rget 4] >> (1+2*$e) & 1}] }
proc receiving {e} { return [expr {[rget 4] >> (2+2*$e) & 1}] }
proc drained {e} {
  # The FIFO is empty and the engine is waiting for more.
  foreach {a b} [spi_read 0x90 2] {}
  return [expr {([num $b] >> (8*$e) & 7) == 0 && ([num $a] >> (4+$e) & 1)}]
}

# ---- I2C on engine 0. One FIFO word per byte: START first, STOP after, byte, acknowledge slot released
proc i2c_word {start stop byte ack} { return [hex [expr {$start << 31 | $stop << 30 | $byte << 22 | $ack << 21}]] }
proc i2c {dev bytes {nread 0}} {
  # Writes bytes, then reads nread bytes after a repeated START. Returns the bytes read; counts missing acknowledges.
  set w [list [i2c_word 1 0 [expr {$dev << 1}] 1]]
  set last [expr {[llength $bytes]-1}]; set i 0
  foreach b $bytes { lappend w [i2c_word 0 [expr {$i == $last && !$nread}] $b 1]; incr i }
  set nw [llength $w]
  if {$nread} {
    lappend w [i2c_word 1 0 [expr {$dev << 1 | 1}] 1]; incr nw
    for {set i 0} {$i < $nread} {incr i} { set e [expr {$i == $nread-1}]; lappend w [i2c_word 0 $e 255 $e] }
  }
  set n [llength $w]
  wr $::TXBUF $w; dma_receive 0 $::RXBUF $n; dma_send 0 $::TXBUF $n
  wait_until "I2C" {![receiving 0]}
  set r {}; set i 0
  foreach v [rd $::RXBUF $n] {
    set v [num $v]
    if {$i < $nw} { if {$v & 1} { incr ::nack } } else { lappend r [expr {$v >> 1 & 255}] }
    incr i
  }
  return $r
}
set nack 0
set CODEC 0x3B
proc creg {a args} { i2c $::CODEC [concat [expr {$a >> 8}] [expr {$a & 255}] $args] }
proc cread {a n} { return [i2c $::CODEC [list [expr {$a >> 8}] [expr {$a & 255}]] $n] }

# ---- display on engine 0: packets of one header and whole words. 0xE3 is the display's no-operation command
proc oled_bytes {dc bytes} {
  while {[llength $bytes] & 3} { lappend bytes [expr {$dc ? 0 : 0xE3}] }
  set w [list [hex [expr {$dc << 31 | (8*[llength $bytes]-1)}]]]
  foreach {a b c d} $bytes { lappend w [hex [expr {$a << 24 | $b << 16 | $c << 8 | $d}]] }
  return $w
}
proc oled_send {words} { wr $::TXBUF $words; dma_send 0 $::TXBUF [llength $words]; wait_until "display" {![sending 0]}; wait_until "display" {[drained 0]} }

# 5x7 letters, one byte per column, lowest bit at the top
set FONT {
  A 7e1111117e B 7f49494936 C 3e41414122 D 7f4141221c E 7f49494941 F 7f09090901 G 3e4149497a H 7f0808087f I 00417f4100
  J 2040413f01 K 7f08142241 L 7f40404040 M 7f020c027f N 7f0408107f O 3e4141413e P 7f09090906 Q 3e4151215e R 7f09192946
  S 4649494931 T 01017f0101 U 3f4040403f V 1f2040201f W 3f4038403f X 6314081463 Y 0708700807 Z 6151494543
  0 3e5149453e 1 00427f4000 2 4261514946 3 2141454b31 4 1814127f10 5 2745454539 6 3c4a494930 7 0171090503 8 3649494936
  9 064949291e - 0808080808 . 0060600000 : 0036360000 / 2010080402 % 2313086462 + 08083e0808 = 1414141414 , 0050300000
}
proc oled_text {lines} {
  # Four lines of 21 characters. Returns 512 bytes in the display's order. An item {bar p} draws a bar p percent long.
  set img {}
  foreach l $lines {
    set row {}
    if {[lindex $l 0] eq "bar"} {
      set n [expr {126*[lindex $l 1]/100}]
      for {set i 0} {$i < 128} {incr i} { lappend row [expr {$i == 0 || $i == 127 ? 0x7e : $i <= $n ? 0x7e : 0x42}] }
    } else {
      foreach c [split [string toupper $l] ""] {
        if {[dict exists $::FONT $c]} { set g [dict get $::FONT $c] } else { set g 0000000000 }
        for {set i 0} {$i < 10} {incr i 2} { lappend row [num [string range $g $i [expr {$i+1}]]] }
        lappend row 0
      }
    }
    while {[llength $row] < 128} { lappend row 0 }
    set img [concat $img [lrange $row 0 127]]
  }
  while {[llength $img] < 512} { lappend img 0 }
  return $img
}
proc oled_show {lines} { oled_send [concat [oled_bytes 0 {0x21 0 127 0x22 0 3}] [oled_bytes 1 [oled_text $lines]]] }

# ---- checker on the I2S pins: frames, wrong frames, shortest and longest frame in clocks, clocks since the last frame
proc read_checker {} { set r {}; foreach v [rd $::CHK 5] { lappend r [num $v] }; return $r }
