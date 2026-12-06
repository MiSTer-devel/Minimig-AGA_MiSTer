#!/bin/sh
set -e
cd "$(dirname "$0")"
verilator --binary --timing --top-module tb_rtg_blit \
	-Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-DECLFILENAME \
	--Mdir obj_dir \
	../system/sim_lib/dpram.sv ../../rtg_blit.v tb_rtg_blit.sv
./obj_dir/Vtb_rtg_blit

verilator --binary --timing --top-module tb_rtg_regs \
	-Wno-fatal -Wno-TIMESCALEMOD -Wno-DECLFILENAME -Wno-PINMISSING \
	--Mdir obj_regs \
	../../rtg.v tb_rtg_regs.sv
./obj_regs/Vtb_rtg_regs
