# Lab session: connects to the ZedBoard, loads the bitstream and the demo. In the Vivado Tcl console:
#   source <this folder>/hw.tcl
# and then: demo            the whole demonstration, about a minute
#           soak 60         repeat it for 60 minutes and keep counting errors
#           capture i2c     save a logic-analyser picture of one protocol: i2c, display or i2s
set zed [file dirname [file normalize [info script]]]
proc pause {ms} { after [expr {int(ceil($ms))}] }
source $zed/demo.tcl

catch { open_hw_manager }
if {[llength [get_hw_servers -quiet]] == 0} { connect_hw_server }
if {[llength [get_hw_devices -quiet]] == 0} { open_hw_target }
set dev [lindex [get_hw_devices xc7z020*] 0]
if {$dev eq ""} { error "No Zynq found. Check the power switch and that the USB cable is in the PROG connector." }
current_hw_device $dev
set_property PROGRAM.FILE $zed/build/lemma.bit $dev
set_property PROBES.FILE $zed/build/lemma.ltx $dev
set_property FULL_PROBES.FILE $zed/build/lemma.ltx $dev
program_hw_devices $dev
refresh_hw_device $dev
if {[llength [get_hw_axis]] == 0} { error "The JTAG port of the design was not found. Is the bitstream the one from build.tcl?" }
reset_hw_axi [get_hw_axis]
find_order
if {[rget 0] != 0x4C4D5A31} { error "Unexpected design on the board: [hex [rget 0]]" }
puts "Connected. Now type: demo"

proc capture {what} {
  # Waits for an edge on one pin while the demo's own traffic makes it. Bits of the picture: 31..24 uo, 23..16 uio enable, 15..8 uio out, 7..0 uio in
  set ila [lindex [get_hw_ilas] 0]
  set p [lindex [get_hw_probes -of_objects $ila] 0]
  array set bit {i2c 0 display 6 i2s 4}
  set pat [string repeat X 32]
  set pat [string replace $pat [expr {31-$bit($what)}] [expr {31-$bit($what)}] [expr {$what eq "display" ? "R" : "F"}]]
  set_property TRIGGER_COMPARE_VALUE eq32'b$pat $p
  set_property CONTROL.TRIGGER_POSITION 200 $ila
  run_hw_ila $ila
  switch $what { i2c { use_program i2c; cread 0x4023 1 } display { show_text {"LOGIC ANALYSER" "SPI CAPTURE"} } }
  wait_on_hw_ila -timeout 1 $ila
  set d [upload_hw_ila_data $ila]
  write_hw_ila_data -force -vcd_file $::zed/build/$what.vcd $d
  write_hw_ila_data -force -csv_file $::zed/build/$what.csv $d
  puts "Saved build/$what.vcd and build/$what.csv"
}
