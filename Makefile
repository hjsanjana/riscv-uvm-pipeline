# -----------------------------------------------------------------------------
# rv32i pipeline + UVM verification environment
#
#   make sim                      build the UVM testbench (Verilator 5.x)
#   make run TEST=rv_hazard_test SEED=7 [PLUSARGS="+trace"]
#   make riscv-tests              official rv32ui/rv32mi suites on the RTL
#   make programs                 C programs (CRC32, quicksort, matmul) on the RTL
#   make regress                  every random test x N seeds
#   make bugs                     mutation testing: every injected bug must be caught
#   make lint                     Verilator -Wall lint of the RTL
# -----------------------------------------------------------------------------
SHELL      := /bin/bash
ROOT       := $(abspath .)
BUILD      ?= $(ROOT)/build
VERILATOR  ?= verilator
JOBS       ?= $(shell nproc)
UVM_HOME   ?= $(ROOT)/third_party/uvm
RISCV_CC   ?= riscv64-unknown-elf-gcc

TEST       ?= rv_smoke_test
SEED       ?= 1
PLUSARGS   ?=
SEEDS      ?= 5

RTL_SRCS := rtl/rv32i_pkg.sv rtl/rv32i_decode.sv rtl/rv32i_alu.sv rtl/rv32i_regfile.sv \
            rtl/rv32i_bpu.sv rtl/rv32i_csr.sv rtl/rv32i_core.sv
RTL_DIR  ?= $(ROOT)/rtl
DV_SRCS  := dv/iss/sv/rvgm_dpi_pkg.sv dv/env/rv_isa_pkg.sv dv/tb/rv_ifs.sv \
            dv/sva/rv32i_core_sva.sv dv/env/rv_tb_pkg.sv dv/tb/tb_top.sv
CPP_SRCS := dv/iss/src/rv32i_model.cc dv/iss/src/disasm.cc dv/iss/src/elf_loader.cc \
            dv/iss/dpi/rvgm_dpi.cc

SIM      := $(BUILD)/obj/Vtb_top

VFLAGS := --binary --timing -j $(JOBS) --top-module tb_top -Mdir $(BUILD)/obj \
          --assert --coverage-user -O2 --timescale 1ns/1ps \
          -Wno-fatal -Wno-lint -Wno-style -Wno-SYMRSVDWORD -Wno-CONSTRAINTIGN \
          +define+UVM_NO_DPI +define+UVM_REPORT_DISABLE_FILE_LINE \
          +incdir+$(UVM_HOME)/src +incdir+$(ROOT)/dv/env +incdir+$(ROOT)/dv/tests \
          -CFLAGS "-I$(ROOT)/dv/iss/include -std=c++17 -O2" \
          $(EXTRA_VFLAGS)

.PHONY: all sim run lint riscv-tests programs regress bugs clean uvm

all: sim

uvm:
	@./scripts/fetch_uvm.sh $(UVM_HOME)

sim: $(SIM)

$(SIM): $(addprefix $(RTL_DIR)/,$(notdir $(RTL_SRCS))) $(DV_SRCS) $(CPP_SRCS) $(wildcard dv/env/*.svh dv/tests/*.svh) | uvm
	@mkdir -p $(BUILD)
	$(VERILATOR) $(VFLAGS) $(UVM_HOME)/src/uvm_pkg.sv \
	  $(addprefix $(RTL_DIR)/,$(notdir $(RTL_SRCS))) $(DV_SRCS) $(addprefix $(ROOT)/,$(CPP_SRCS)) \
	  -o Vtb_top > $(BUILD)/build.log 2>&1 || (tail -40 $(BUILD)/build.log; exit 1)
	@echo "built $(SIM)"

run: sim
	@mkdir -p $(BUILD)/runs
	$(SIM) +UVM_TESTNAME=$(TEST) +verilator+seed+$(SEED) +UVM_VERBOSITY=UVM_LOW \
	  +verilator+coverage+file+$(BUILD)/runs/$(TEST)_$(SEED).dat $(PLUSARGS) \
	  | tee $(BUILD)/runs/$(TEST)_$(SEED).log
	@grep -q "TEST PASSED" $(BUILD)/runs/$(TEST)_$(SEED).log

lint:
	$(VERILATOR) --lint-only -Wall -Wno-DECLFILENAME -Wno-MULTITOP $(RTL_SRCS) --top-module rv32i_core

# ---------------------------------------------------------------- directed suites
riscv-tests: sim
	@RISCV_CC=$(RISCV_CC) ./scripts/build_riscv_tests.sh $(BUILD)/riscv-tests
	@./scripts/run_elfs.sh $(SIM) $(BUILD)/riscv-tests

programs: sim
	@$(MAKE) -s -C sw BUILD=$(BUILD)/sw RISCV_CC=$(RISCV_CC)
	@./scripts/run_elfs.sh $(SIM) $(BUILD)/sw $(ROOT)/sw/cpi_budget.json

# ---------------------------------------------------------------- random regression
regress: sim
	@./scripts/regress.sh $(SIM) $(BUILD)/regress $(SEEDS)

# ---------------------------------------------------------------- mutation testing
bugs:
	@./scripts/mutation_test.py

clean:
	rm -rf $(BUILD)
