# The board demo. In Vivado's hardware manager: source hw.tcl once, then call `demo`, `soak <minutes>` or `capture <name>`.
source [file dirname [file normalize [info script]]]/lemma.tcl
set CLK 60000000.0
set VOL 37                   ;# 57 is 0 dB, so this is -20 dB: safe for headphones
set results {}
set ORIENT {0xA1 0xC8}        ;# which way up the display is; `flip` turns it round
proc say {s} { puts $s; flush stdout }
proc verdict {name ok detail} { lappend ::results [list $name $ok]; say [format "%-6s %-34s %s" [expr {$ok ? "PASS" : "FAIL"}] $name $detail] }

# ---- engine 0 changes protocol; engine 1 is never touched
set now ""
set swaps 0
proc use_program {name} {
  if {$::now eq $name} return
  if {$::now ne ""} { wait_until "engine 0 to finish" {[drained 0]}; incr ::swaps }
  load_engine 0 $name; start_engine 0; set ::now $name
}
proc show_text {lines} { use_program oled; oled_show $lines }

proc reset_chip {} {
  rset 1 0; rset 8 0 0 0 0 0 12; rset 16 0 0 0 0 0 12; set ::now ""; set ::running 0; pause 1; rset 1 1; pause 1; rset 4 0
}
proc identity {} {
  set id [spi_read 0xA0 1]
  verdict "chip identity over SPI" [expr {$id eq "4c454d02"}] "read $id, expected 4c454d02"
}

# ---- display. The chip drives its reset and its two supply switches (low = on) as well as the data
proc oled_power {on res vbat} {
  # uio 0,1 idle high and open drain (I2C); 2..6 driven (I2S, display); outputs uo 1..3 = reset, VDD off, VBAT off
  set_pins [expr {3 | $res << 9 | (!$on) << 10 | (!$vbat) << 11}] 0x7F 0x03
}
proc display_on {} {
  oled_power 0 0 0; rset 1 3; pause 2
  oled_power 1 0 0; pause 2; oled_power 1 1 0; pause 2
  use_program oled
  oled_send [oled_bytes 0 [concat {0xAE 0xD5 0x80 0xA8 0x1F 0xD3 0x00 0x40 0x8D 0x14 0x20 0x00} $::ORIENT {0xDA 0x02 0x81 0x8F 0xD9 0xF1 0xDB 0x40 0xA4 0xA6}]]
  oled_show {{} {} {} {}}
  oled_power 1 1 1; pause 100
  oled_send [oled_bytes 0 {0xAF}]
  oled_show {"LEMMA" "PROTOCOL EMULATOR" "SPI DISPLAY PROGRAM" "8 INSTRUCTIONS"}
  verdict "display (SPI + D/C)" 1 "look: four lines of text must be readable"
}

proc flip {} {
  set ::ORIENT [expr {$::ORIENT eq {0xA1 0xC8} ? {0xA0 0xC0} : {0xA1 0xC8}}]
  use_program oled; oled_send [oled_bytes 0 $::ORIENT]; oled_show {"LEMMA" "PROTOCOL EMULATOR" "SPI DISPLAY PROGRAM" "8 INSTRUCTIONS"}
}

# ---- audio codec: ADAU1761 at address 0x3B, 12 MHz master clock = 512 x 23437.5 Hz, no PLL
proc codec_on {} {
  use_program i2c
  set ::nack 0
  creg 0x4000 0x03; pause 10
  set regs {0x40F9 0x7F  0x40FA 0x03  0x40F5 0x01  0x4015 0x00  0x4016 0x00  0x4017 0x00  0x401C 0x21  0x401E 0x41  0x4020 0x03
    0x4021 0x09  0x4029 0x03  0x402A 0x03  0x40F2 0x01  0x40F3 0x01}
  foreach v {0x4023 0x4024} { lappend regs $v [expr {$::VOL << 2 | 3}] }
  foreach v {0x4025 0x4026} { lappend regs $v [expr {$::VOL << 2 | 2}] }
  foreach {a v} $regs { creg $a $v }
  set wrong 0
  foreach {a v} $regs { set g [cread $a 1]; if {$g != $v} { incr wrong; say "       register $a wrote $v read $g" } }
  verdict "codec registers over I2C" [expr {!$wrong && !$::nack}] "[expr {[llength $regs]/2}] written and read back, $wrong wrong, $::nack missing acknowledges"
}
set i2c_bytes 0
set i2c_bad 0
proc codec_memory {{words 1024}} {
  # The codec's parameter RAM (4 bytes a word, top 4 bits unused) and program RAM (5 bytes a word), both readable
  foreach {base size} {0x0000 4 0x0800 5} {
    set step [expr {500/$size}]
    foreach pass {write read} {
      if {$pass eq "write"} { set seed [expr {int(rand()*2000000000)+1}] }
      expr {srand($seed)}
      for {set a 0} {$a < $words} {incr a $step} {
        set n [expr {min($step, $words-$a)}]; set d {}
        for {set i 0} {$i < $n*$size} {incr i} { set b [expr {int(rand()*256)}]; if {$size == 4 && $i % 4 == 0} { set b [expr {$b & 15}] }; lappend d $b }
        if {$pass eq "write"} { creg [expr {$base+$a}] {*}$d } else {
          foreach x $d y [cread [expr {$base+$a}] [llength $d]] { incr ::i2c_bytes; if {$x ne $y} { incr ::i2c_bad } }
        }
      }
    }
    expr {srand([clock clicks] & 0x7fffffff)}
  }
}

# ---- music: Beethoven, Ode to Joy, 16 beats, two samples per memory word
proc make_tune {words} {
  set n [expr {2*$words}]; set beat [expr {$n/16.0}]; set fs [expr {$::CLK/2560}]
  set notes {E4 1 E4 1 F4 1 G4 1 G4 1 F4 1 E4 1 D4 1 C4 1 C4 1 D4 1 E4 1 E4 1.5 D4 .5 D4 2}
  array set st {C -9 D -7 E -5 F -4 G -2 A 0 B 2}
  set sine {}; for {set i 0} {$i < 1024} {incr i} { lappend sine [expr {sin(2*3.14159265358979*$i/1024)}] }
  set out {}; set hi ""; set t 0.0; set k 0
  foreach {nt len} $notes {
    set f [expr {440.0*pow(2, $st([string index $nt 0])/12.0)}]; set inc [expr {1024*$f/$fs}]
    set end [expr {int(($t+$len)*$beat)}]; set ph 0.0; set env 1.0; set j 0; set dec [expr {exp(-3.0/$fs)}]
    set stop [expr {$end-$k}]
    while {$k < $end} {
      set p [expr {int($ph)}]
      set a [expr {$env*([lindex $sine [expr {$p & 1023}]] + .35*[lindex $sine [expr {2*$p & 1023}]] + .15*[lindex $sine [expr {3*$p & 1023}]])}]
      set edge [expr {min(1.0, $j/150.0, ($stop-$j)/300.0)}]
      set v [format %04x [expr {int(14000*$a*$edge) & 0xffff}]]
      if {$k & 1} { lappend out $hi$v } else { set hi $v }
      set ph [expr {$ph+$inc}]; set env [expr {$env*$dec}]; incr k; incr j
    }
    set t [expr {$t+$len}]
  }
  while {[llength $out] < $words} { lappend out 00000000 }
  return $out
}
proc music_on {{words 0}} {
  if {!$words} { set words $::TUNEW }
  say "       loading [expr {4*$words/1024}] kB of music over JTAG ..."
  wr $::TUNE [make_tune $words]
  load_engine 1 i2s
  rset 1 7; wr $::CHK 00000000
  dma_send 1 $::TUNE [expr {2*$words}] 3
  start_engine 1; pause 5
  foreach {n bad lo hi late} [read_checker] {}
  verdict "I2S stream" [expr {$n > 0 && !$bad}] "$n frames so far, $bad wrong"
}
proc music_off {} { chip_control [expr {$::running & 1}] 0 2; rset 21 4 }
proc volume {v} { set v [expr {max(0, min(57, $v))}]; use_program i2c; foreach r {0x4023 0x4024} { creg $r [expr {$v << 2 | 3}] }; foreach r {0x4023 0x4024} { incr ::i2c_bytes; if {[cread $r 1] != ($v << 2 | 3)} { incr ::i2c_bad } } }

# ---- the point of the demo: engine 0 changes protocol again and again while engine 1 streams
proc live {rounds} {
  set s0 $::swaps
  for {set i 0} {$i < $rounds} {incr i} {
    set v [expr {$::VOL - abs($i % 12 - 6)}]
    volume $v
    foreach {n bad lo hi late} [read_checker] {}
    show_text [list "LIVE SWAPS $::swaps" "FRAMES $n" "WRONG $bad  I2C BAD $::i2c_bad" [list bar [expr {100*$v/57}]]]
  }
  volume $::VOL
  foreach {n bad lo hi late} [read_checker] {}
  set err [expr {[rget 4] >> 8 & 255}]
  verdict "protocol swaps during audio" [expr {!$bad && $lo == 2560 && $hi == 2560 && !$err && $late < 5120}] \
    "[expr {$::swaps-$s0}] swaps, $n frames, $bad wrong, frame time $lo to $hi clocks (exact: 2560)"
}
proc memory_test {{words 1024}} {
  set b0 $::i2c_bytes; use_program i2c; codec_memory $words
  verdict "codec memory over I2C" [expr {!$::i2c_bad && !$::nack}] "[expr {$::i2c_bytes-$b0}] random bytes written and read back, $::i2c_bad wrong"
}
proc demo {} {
  set ::results {}; set ::i2c_bytes 0; set ::i2c_bad 0
  reset_chip; identity; display_on; codec_on; memory_test; music_on; live 20
  set f 0; foreach r $::results { if {![lindex $r 1]} { incr f } }
  say "==== [llength $::results] checks, $f failed ===="
  return $f
}
proc soak {minutes} {
  set t0 [clock seconds]; set end [expr {$t0 + int(60*$minutes)}]; set passes 0
  while {[clock seconds] < $end} {
    use_program i2c; codec_memory; live 10; incr passes
    foreach {n bad lo hi late} [read_checker] {}
    say [format "%s  %6d s  swaps %d  I2C bytes %d wrong %d  audio frames %d wrong %d  frame %d..%d clocks" \
      [clock format [clock seconds] -format %H:%M:%S] [expr {[clock seconds]-$t0}] $::swaps $::i2c_bytes $::i2c_bad $n $bad $lo $hi]
  }
}
