# Builds the ZedBoard bitstream. No board needed. From this folder:
#   vivado -mode batch -notrace -source build.tcl        (on Windows, build.bat does this)
# Finished synthesis is kept: run it again after an interruption and it goes on from there.
# Results go to build/: lemma.bit, lemma.ltx, timing.txt, utilization.txt, and a project you can open in Vivado.
set here [file dirname [file normalize [info script]]]
set src  [file normalize $here/../src]
set part xc7z020clg484-1
proc say {s} { puts "LEMMA: $s ([clock format [clock seconds] -format %H:%M:%S])"; flush stdout }
proc create {} {
  global here src part
  create_project -force lemma_zed $here/build/project -part $part
  set_property target_language Verilog [current_project]
  foreach f {project lemma_host lemma_core lemma_engine lemma_fifo lemma_arith} { add_files -norecurse $src/$f.v }
  add_files -norecurse [glob $here/rtl/*.v]
  add_files -fileset constrs_1 -norecurse $here/zed.xdc

  create_ip -name jtag_axi -module_name jtag_axi_0
  set_property -dict [list CONFIG.PROTOCOL {0} CONFIG.M_AXI_DATA_WIDTH {32} CONFIG.M_AXI_ADDR_WIDTH {32} CONFIG.M_AXI_ID_WIDTH {1}] [get_ips jtag_axi_0]
  create_ip -name ila -module_name ila_0
  set_property -dict [list CONFIG.C_NUM_OF_PROBES {1} CONFIG.C_PROBE0_WIDTH {32} CONFIG.C_DATA_DEPTH {8192} CONFIG.C_EN_STRG_QUAL {1}] [get_ips ila_0]
  generate_target all [get_ips]
  set_property top zed_top [current_fileset]
  update_compile_order -fileset sources_1
}
file mkdir $here/build
set ready 0
if {[file exists $here/build/project/lemma_zed.xpr]} {
  open_project $here/build/project/lemma_zed.xpr
  set r [get_runs synth_1]
  if {[get_property PROGRESS $r] eq "100%" && ![get_property NEEDS_REFRESH $r]} { set ready 1 } else { close_project }
}

# One process at a time and no helper processes, so that a laptop does not run out of memory. A step that dies is tried again.
if {$ready} { say "synthesis is already done" } else {
  create
  set_param general.maxThreads 1
  for {set try 1} {$try <= 3} {incr try} {
    say "synthesis, attempt $try"
    if {[catch { launch_runs synth_1 -jobs 1; wait_on_run synth_1 } msg]} { say "stopped: $msg" }
    if {[get_property PROGRESS [get_runs synth_1]] eq "100%"} break
    foreach x [get_runs *synth_1] { if {[get_property PROGRESS $x] ne "100%"} { say "not finished: $x"; catch { reset_run $x } } }
    after 5000
  }
  if {$try > 3} { say "SYNTHESIS FAILED"; exit 1 }
}

# Everything else runs inside this process. Only the debug hub, during optimisation, needs one more.
set_param general.maxThreads 2
for {set try 1} {$try <= 3} {incr try} {
  say "optimising, attempt $try"
  open_run synth_1
  if {![catch { opt_design } msg]} break
  say "stopped: $msg"; close_design; after 5000
}
if {$try > 3} { say "OPTIMISATION FAILED"; exit 1 }
foreach c {place_design phys_opt_design route_design} { say $c; if {[catch { $c } msg]} { say "FAILED: $msg"; exit 1 } }
write_checkpoint -force $here/build/routed.dcp
say "writing reports and bitstream"
report_timing_summary -file $here/build/timing.txt
report_utilization -file $here/build/utilization.txt
report_drc -file $here/build/drc.txt
if {[catch { write_bitstream -force $here/build/lemma.bit } msg]} { say "FAILED: $msg"; exit 1 }
write_debug_probes -force $here/build/lemma.ltx
set setup [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set hold  [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "=================================================="
puts "LEMMA: worst setup slack $setup ns, worst hold slack $hold ns at 60 MHz"
puts [expr {$setup >= 0 && $hold >= 0 ? "LEMMA: BUILD OK" : "LEMMA: TIMING FAILED"}]
puts "=================================================="
