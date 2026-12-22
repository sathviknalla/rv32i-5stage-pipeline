set part "xc7a100tcsg324-1"
set top "rv32i_core"

read_verilog rv32i_core.v
read_xdc constraints.xdc

synth_design -top $top -part $part -mode out_of_context
report_timing_summary -file reports/timing.rpt
report_utilization -file reports/util.rpt
report_power -file reports/power.rpt

opt_design
place_design
route_design
report_timing_summary -file reports/timing_impl.rpt
report_utilization -file reports/util_impl.rpt
report_power -file reports/power_impl.rpt

exit
