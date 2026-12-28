# Builds the ZedBoard bitstream. No board needed. From this folder:
#   vivado -mode batch -source build.tcl
# Results go to build/: lemma.bit, lemma.ltx, timing.txt, utilization.txt, and a project you can open in Vivado.
set here [file dirname [file normalize [info script]]]
set src  [file normalize $here/../src]
set part xc7z020clg484-1
file mkdir $here/build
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

# One process at a time and no helper processes, so that a laptop does not run out of memory. A step that dies is tried again.
proc unfinished {} { set r {}; foreach x [get_runs *synth_1] { if {[get_property PROGRESS $x] ne "100%"} { lappend r $x } }; return $r }
proc step {what run args} {
  for {set try 1} {$try <= 3} {incr try} {
    puts "LEMMA: $what, attempt $try, [clock format [clock seconds] -format %H:%M:%S]"; flush stdout
    if {[catch { launch_runs $run -jobs 1 {*}$args; wait_on_run $run } msg]} { puts "LEMMA: stopped: $msg" }
    if {[get_property PROGRESS [get_runs $run]] eq "100%"} return
    if {$run eq "synth_1"} { foreach x [unfinished] { puts "LEMMA: not finished: $x"; catch { reset_run $x } } } else { catch { reset_run $run } }
    after 5000
  }
  puts "LEMMA: $what FAILED"; exit 1
}
set_param general.maxThreads 1
step "synthesis" synth_1
set_param general.maxThreads 2
set_property STEPS.PHYS_OPT_DESIGN.IS_ENABLED true [get_runs impl_1]
step "placing, routing and bitstream" impl_1 -to_step write_bitstream

puts "LEMMA: writing reports"
open_run impl_1
report_timing_summary -file $here/build/timing.txt
report_utilization -file $here/build/utilization.txt
set run [get_property DIRECTORY [get_runs impl_1]]
file copy -force $run/zed_top.bit $here/build/lemma.bit
write_debug_probes -force $here/build/lemma.ltx
set setup [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set hold  [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "=================================================="
puts "LEMMA: worst setup slack $setup ns, worst hold slack $hold ns at 60 MHz"
puts [expr {$setup >= 0 && $hold >= 0 ? "LEMMA: BUILD OK" : "LEMMA: TIMING FAILED"}]
puts "=================================================="
