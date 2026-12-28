# Checks everything about the lab session that can be checked without the board: inside the real Vivado, on the real files.
# On Windows, double-click rehearse.bat.
set zed [file dirname [file normalize [info script]]]
set bad 0
proc result {ok what detail} { if {!$ok} { incr ::bad }; puts [format "LEMMA: %-5s %-34s %s" [expr {$ok ? "OK" : "WRONG"}] $what $detail] }
puts "LEMMA: Tcl [info patchlevel]"

# 1. None of our command names may already mean something to Vivado
set names {}
foreach f {lemma.tcl demo.tcl hw.tcl} {
  set h [open $zed/$f]; foreach {- n} [regexp -all -inline -line {^proc ([a-z0-9_]+)} [read $h]] { lappend names $n }; close $h
}
set clash {}
foreach n [lsort -unique $names] { if {[llength [info commands ::$n]]} { lappend clash $n } }
result [expr {![llength $clash]}] "command names" "[llength [lsort -unique $names]] names, already used by Vivado: [expr {[llength $clash] ? $clash : "none"}]"

# 2. The library and the demo load, and work on a pretended memory
proc pause {ms} {}
if {[catch {
  source $zed/demo.tcl
  proc run_txn {type addr n data} {
    scan $addr %x a; set r {}
    for {set i 0} {$i < $n} {incr i} {
      set k [expr {$a/4+$i}]
      if {$type eq "write"} { set ::mem($k) [lindex $data $i] } else { lappend r $::mem($k) }
    }
    return $r
  }
  find_order
  set t [clock milliseconds]; set tune [make_tune $TUNEW]; set t [expr {[clock milliseconds]-$t}]
  wr $TUNE $tune; set same [expr {[rd $TUNE $TUNEW] eq $tune}]
  set h 0; foreach b [oled_text {"LEMMA 0123456789" "PROTOCOL EMULATOR" {bar 40} "I2C SPI I2S: OK"}] { set h [expr {($h*31+$b) % 1000000007}] }
} msg]} { result 0 "scripts" $msg } else {
  result [expr {$same && [llength $tune] == 93184}] "music" "made in [format %.1f [expr {$t/1000.0}]] s, moved in bursts and read back"
  result [expr {$h == 516159431}] "display text" "picture code $h"
}

# 3. The files that go to the board
foreach f {lemma.bit lemma.ltx} { result [file exists $zed/build/$f] $f [expr {[file exists $zed/build/$f] ? "[file size $zed/build/$f] bytes" : "missing"}] }
if {[file exists $zed/build/lemma.bit]} {
  set h [open $zed/build/lemma.bit rb]; set head [read $h 300]; close $h
  result [string match "*zed_top*7z020clg484*" $head] "bitstream header" "for the ZedBoard's chip"
}

# 4. Vivado's hardware server starts. With no board connected, finding nothing is right
if {[catch { open_hw_manager; connect_hw_server } msg]} { result 0 "hardware server" $msg } else {
  result 1 "hardware server" "started; boards found: [llength [get_hw_targets -quiet]]"
  catch { disconnect_hw_server }
}

# 5. The driver for the board's USB programming port
set sys [expr {[info exists env(SystemRoot)] ? [file normalize $env(SystemRoot)] : ""}]
if {$sys ne ""} {
  set drv ""; catch { set drv [exec $sys/System32/pnputil.exe /enum-drivers] }
  set usb [regexp -nocase {digilent|ftdibus} $drv]
  result $usb "USB cable driver" [expr {$usb ? "installed" : "NOT FOUND: install it before the lab, see the message in the chat"}]
}
puts "=================================================="
puts [expr {$bad ? "LEMMA: $bad THINGS TO FIX BEFORE THE LAB" : "LEMMA: READY FOR THE LAB"}]
puts "=================================================="
