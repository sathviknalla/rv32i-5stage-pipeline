.PHONY: test archtest lockstep

test:
	python3 tests/gen_rv32i_tests.py
	iverilog -o sim_rv32i.vvp rv32i_core.v instr_mem.v data_mem.v tb_rv32i_core.v
	vvp sim_rv32i.vvp

archtest:
	python3 verif/arch_test/run_act4.py

lockstep:
	python3 verif/lockstep/run_lockstep.py 100 200
