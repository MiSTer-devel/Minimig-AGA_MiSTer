#!/bin/sh
set -e
cd "$(dirname "$0")"
verilator --binary --timing --top-module tb_rtg_ddr \
	-Wno-fatal -Wno-WIDTH -Wno-TIMESCALEMOD -Wno-PINMISSING \
	--Mdir obj_dir \
	../system/sim_lib/dpram.sv ../system/ddr3_model.sv \
	../../cpu_cache_new.v ../../A2065/a2065_ddram_arbiter.v \
	../../ddram_ctrl.v tb_rtg_ddr.sv
./obj_dir/Vtb_rtg_ddr
