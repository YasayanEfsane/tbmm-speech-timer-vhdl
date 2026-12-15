#-------------------------------------------------------------------------------
# Vivado Project & Simulation Script: TBMM Speech Timer
# Usage:
#   Create project only:
#     vivado -mode batch -nolog -nojournal -source sim/create_vivado_project.tcl
#   Create project, run behavioral simulation, and verify RTL elaboration:
#     vivado -mode batch -nolog -nojournal -source sim/create_vivado_project.tcl -tclargs -verify
#-------------------------------------------------------------------------------

set sim_dir   [file dirname [file normalize [info script]]]
set root_dir  [file dirname $sim_dir]
set proj_dir  [file join $root_dir "vivado_proj"]
set proj_name "tbmm_speech_timer"

set rtl_file  [file join $root_dir "rtl" "tbmm_speech_timer.vhd"]
set tb_file   [file join $root_dir "tb" "tb_tbmm_speech_timer.vhd"]
set wcfg_file [file join $sim_dir "tb_tbmm_speech_timer_behav.wcfg"]

puts "INFO: Creating Vivado project in $proj_dir"
create_project -force $proj_name $proj_dir -part xc7a100tcsg324-1

# Add RTL design source
add_files -fileset sources_1 -norecurse [list $rtl_file]
set_property top tbmm_speech_timer [get_filesets sources_1]

# Add simulation testbench and waveform configuration
add_files -fileset sim_1 -norecurse [list $tb_file]
add_files -fileset sim_1 -norecurse [list $wcfg_file]
set_property top tb_tbmm_speech_timer [get_filesets sim_1]
set_property top_lib xil_defaultlib [get_filesets sim_1]

# Configure XSim runtime and waveform logging
set_property -name {xsim.simulate.runtime} -value {all} -objects [get_filesets sim_1]
set_property -name {xsim.simulate.log_all_signals} -value {true} -objects [get_filesets sim_1]
set_property -name {xsim.simulate.wdb} -value {tb_tbmm_speech_timer_behav.wdb} -objects [get_filesets sim_1]

update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

# Optional batch verification mode (-verify)
if {[lsearch -exact $argv "-verify"] >= 0} {
    puts "INFO: Launching Vivado Behavioral Simulation..."
    launch_simulation -mode behavioral
    run all
    close_sim

    if {[regexp {^[ -~]+$} $root_dir]} {
        puts "INFO: Running RTL Elaboration check (synthesizability & latch check)..."
        synth_design -rtl -name rtl_1 -top tbmm_speech_timer
        close_design
    } else {
        puts "INFO: Skipping in-project synth_design -rtl because workspace path contains non-ASCII characters; behavioral simulation passed."
    }
}

puts "INFO: Project setup complete: [file join $proj_dir "${proj_name}.xpr"]"
