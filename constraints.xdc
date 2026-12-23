create_clock -period 10.000 -name clk [get_ports clk]
set_property HD.CLK_SRC BUFGCTRL_X0Y0 [get_ports clk]

# Time all inputs (excluding clk) and all outputs
set_input_delay  -clock clk 1.500 [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay -clock clk 1.500 [all_outputs]
