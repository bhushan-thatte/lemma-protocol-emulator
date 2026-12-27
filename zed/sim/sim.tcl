# Stands in for Vivado's hardware manager: the same command names, connected to the simulated board.
# Set SWAP to 1 or 2 to return and accept burst words in the opposite order, which the library must notice by itself.
set simdir [file dirname [file normalize [info script]]]
set swap [expr {[info exists env(SWAP)] ? $env(SWAP) : 0}]
set pipe [open "|$simdir/obj/Vzed_sys [expr {[info exists env(GAP)] ? $env(GAP) : 2000}]" r+]
proc ask {c} { puts $::pipe $c; flush $::pipe; if {[gets $::pipe r] < 0} { error "simulator stopped" }; return $r }
proc get_hw_axis {args} { return sim_axi }
proc create_hw_axi_txn {args} {
  set pos {}; array set o {-data ""}
  for {set i 0} {$i < [llength $args]} {incr i} {
    set a [lindex $args $i]
    if {$a eq "-force"} continue
    if {[string index $a 0] eq "-"} { incr i; set o($a) [lindex $args $i] } else { lappend pos $a }
  }
  if {[llength $pos] != 2 || $o(-len) < 1 || $o(-len) > 256} { error "bad transaction: $args" }
  set ::txn([lindex $pos 0]) [array get o]; return [lindex $pos 0]
}
proc run_hw_axi {args} {
  set t [lindex $args end]; array set o $::txn($t)
  if {$o(-type) eq "write"} {
    set d [split $o(-data) _]; if {[llength $d] != $o(-len)} { error "length" }
    if {$::swap & 1} { set d [lreverse $d] }
    if {[ask "w $o(-address) $o(-len) $d"] ne "ok"} { error "write" }
  } else {
    set r [ask "r $o(-address) $o(-len)"]
    if {$::swap & 2} { set d {}; for {set i 0} {$i < $o(-len)} {incr i} { set d [concat [string range $r [expr {8*$i}] [expr {8*$i+7}]] $d] }; set r [join $d ""] }
    lappend ::txn($t) -result $r
  }
}
proc get_property {name t} { array set o $::txn($t); return $o(-result) }
proc pause {ms} { ask "t [expr {int(60000*$ms)}]" }
proc screen {} { return [split [ask i] /] }
