create_clock -period 10.000 -name clk [get_ports clk]
set_property HD.CLK_SRC BUFGCTRL_X0Y0 [get_ports clk]

# Explicit input/output delays so all ports are timed (no untimed I/O)
set_input_delay  -clock clk 1.500 [remove_from_collection [all_inputs] [get_ports clk]]
set_output_delay -clock clk 1.500 [all_outputs]
