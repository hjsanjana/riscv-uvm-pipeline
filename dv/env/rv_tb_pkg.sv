// -----------------------------------------------------------------------------
// rv_tb_pkg - the UVM environment for rv32i_core
// -----------------------------------------------------------------------------
`include "uvm_macros.svh"

package rv_tb_pkg;
  import uvm_pkg::*;
  import rv_isa_pkg::*;
  import rvgm_dpi_pkg::*;

  `include "rv_env_cfg.svh"
  `include "rv_txns.svh"
  `include "rv_instr_block.svh"
  `include "rv_program_gen.svh"
  `include "rv_agents.svh"
  `include "rv_scoreboard.svh"
  `include "rv_coverage.svh"
  `include "rv_env.svh"
  `include "rv_tests.svh"
endpackage : rv_tb_pkg
