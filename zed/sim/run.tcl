# Runs the lab script against the simulated board. Arguments: codec memory words, music words, swap rounds
source [file dirname [file normalize [info script]]]/sim.tcl
source $simdir/../demo.tcl
foreach {mw tw rounds} $argv {}
find_order; say "burst order: write [lindex $order 0], read [lindex $order 1]"
reset_chip; identity; display_on; puts [join [screen] \n]
codec_on; memory_test $mw; music_on $tw; live $rounds
puts [join [screen] \n]
foreach {clk pcm cb ob lit} [ask s] {}
say "simulated [format %.3f [expr {$clk/60e6}]] s; codec heard $pcm samples, $cb I2C data bytes; display got $ob bytes"
ask "a $simdir/obj/heard.raw"
set e [ask e]; verdict "device models" [expr {$e eq "none"}] "data-sheet violations: $e"
set f 0; foreach r $results { if {![lindex $r 1]} { incr f } }
say "==== [llength $results] checks, $f failed ===="
exit $f
