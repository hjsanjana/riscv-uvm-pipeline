// -----------------------------------------------------------------------------
// rv_env_cfg - every knob of the environment in one object.
// Tests set defaults; any knob can be overridden from the command line
// (+num_blocks=, +hazard_pct=, +dmem_stall_pct=, ...) so the regression
// framework can sweep them without recompiling.
// -----------------------------------------------------------------------------
class rv_env_cfg extends uvm_object;
  `uvm_object_utils(rv_env_cfg)

  // ---------------------------------------------------- program generation
  int unsigned num_blocks      = 120;   // 16-instruction constrained-random blocks
  int unsigned loop_pct        = 15;    // % of blocks wrapped in a counted loop
  int unsigned call_pct        = 8;     // % of blocks that call a leaf function
  int unsigned num_funcs       = 3;
  int unsigned hazard_pct      = 50;    // % of operands that read a recent rd
  int unsigned exc_pct         = 0;     // % of instructions that should trap
  // Instruction-mix weights
  int unsigned w_alu = 20, w_alu_imm = 20, w_lui = 4, w_load = 12, w_store = 10,
               w_branch = 12, w_jal = 3, w_jalr = 3, w_csr = 3, w_fence = 1;
  int unsigned mem_window      = 256;   // bytes either side of x30 used by ld/st

  // ---------------------------------------------------- memory agent
  int unsigned imem_stall_pct  = 0;     // probability a cycle starts a wait burst
  int unsigned dmem_stall_pct  = 0;
  int unsigned max_stall_burst = 4;

  // ---------------------------------------------------- run control
  string       elf_file        = "";    // run a compiled ELF instead of a random program
  int unsigned max_cycles      = 400_000;
  int unsigned max_mismatches  = 1;     // stop after this many scoreboard errors
  bit          trace_en        = 0;     // print every retired instruction
  real         max_cpi         = 0.0;   // performance gate (0 = off)

  function new(string name = "rv_env_cfg");
    super.new(name);
  endfunction

  // Command-line overrides
  function void apply_plusargs();
    void'($value$plusargs("num_blocks=%d",      num_blocks));
    void'($value$plusargs("loop_pct=%d",        loop_pct));
    void'($value$plusargs("call_pct=%d",        call_pct));
    void'($value$plusargs("hazard_pct=%d",      hazard_pct));
    void'($value$plusargs("exc_pct=%d",         exc_pct));
    void'($value$plusargs("w_branch=%d",        w_branch));
    void'($value$plusargs("w_load=%d",          w_load));
    void'($value$plusargs("w_store=%d",         w_store));
    void'($value$plusargs("w_csr=%d",           w_csr));
    void'($value$plusargs("w_jalr=%d",          w_jalr));
    void'($value$plusargs("mem_window=%d",      mem_window));
    void'($value$plusargs("imem_stall_pct=%d",  imem_stall_pct));
    void'($value$plusargs("dmem_stall_pct=%d",  dmem_stall_pct));
    void'($value$plusargs("max_stall_burst=%d", max_stall_burst));
    void'($value$plusargs("elf=%s",             elf_file));
    void'($value$plusargs("max_cycles=%d",      max_cycles));
    void'($value$plusargs("max_mismatches=%d",  max_mismatches));
    void'($value$plusargs("max_cpi=%f",         max_cpi));
    if ($test$plusargs("trace")) trace_en = 1;
  endfunction

  virtual function string convert2string();
    return $sformatf({"blocks=%0d loop=%0d%% call=%0d%% hazard=%0d%% exc=%0d%% ",
                      "imem_stall=%0d%% dmem_stall=%0d%% burst<=%0d elf='%s'"},
                     num_blocks, loop_pct, call_pct, hazard_pct, exc_pct,
                     imem_stall_pct, dmem_stall_pct, max_stall_burst, elf_file);
  endfunction
endclass : rv_env_cfg
