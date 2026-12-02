// -----------------------------------------------------------------------------
// Tests. Each random test only changes knobs; the base test does the work:
//   1. build a program (constrained-random) or load an ELF
//   2. load it into the RTL memory model AND the golden model
//   3. release reset, run until the program writes TOHOST (or time out)
//   4. compare the final memory image, report PASS/FAIL
// -----------------------------------------------------------------------------
class rv_base_test extends uvm_test;
  `uvm_component_utils(rv_base_test)

  rv_env     env;
  rv_env_cfg cfg;
  bit [31:0] tohost_value;
  bit        timed_out;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Derived tests override this to set their knob defaults
  virtual function void configure(rv_env_cfg c);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cfg = rv_env_cfg::type_id::create("cfg");
    configure(cfg);
    cfg.apply_plusargs();
    uvm_config_db#(rv_env_cfg)::set(this, "env", "cfg", cfg);
    env = rv_env::type_id::create("env", this);
  endfunction

  function void end_of_elaboration_phase(uvm_phase phase);
    `uvm_info("CFG", cfg.convert2string(), UVM_NONE)
  endfunction

  // ---------------------------------------------------------------- loading
  virtual function void load_program();
    if (cfg.elf_file != "") begin
      int unsigned entry, tohost;
      if (rvgm_load_elf(env.sb.iss, cfg.elf_file, entry, tohost) != 0)
        `uvm_fatal("ELF", $sformatf("cannot load %s", cfg.elf_file))
      if (entry != BOOT_PC)
        `uvm_fatal("ELF", $sformatf("entry %08h != reset PC %08h", entry, BOOT_PC))
      if (tohost == 0)
        `uvm_fatal("ELF", "program has no 'tohost' symbol")
      // Copy the model's memory image into the RTL memory model
      for (int unsigned a = RAM_BASE; a < RAM_BASE + RAM_BYTES; a += 4)
        env.mem_vif.bd_write(a, rvgm_mem_read(env.sb.iss, a));
      env.mem_mon.tohost = tohost;
      `uvm_info("ELF", $sformatf("loaded %s (tohost @ %08h)", cfg.elf_file, tohost), UVM_LOW)
    end else begin
      rv_program_gen gen  = rv_program_gen::type_id::create("gen");
      rv_program     prog = gen.build(cfg);
      foreach (prog.image[a]) env.sb.load_word(a, prog.image[a]);
      env.mem_mon.tohost = prog.tohost;
    end
    env.sb.reset_model(BOOT_PC);
  endfunction

  // ---------------------------------------------------------------- run
  task run_phase(uvm_phase phase);
    phase.raise_objection(this);
    env.mem_vif.rst_n = 1'b0;
    env.mem_vif.bd_clear();
    load_program();
    repeat (5) @(posedge env.mem_vif.clk);
    env.mem_vif.rst_n = 1'b1;

    fork
      env.mem_mon.tohost_ev.wait_trigger();
      begin
        repeat (cfg.max_cycles) @(posedge env.mem_vif.clk);
        timed_out = 1;
      end
    join_any
    disable fork;
    tohost_value = env.mem_mon.tohost_value;

    // Drain the pipeline so the TOHOST store and everything older retires
    repeat (10) @(posedge env.mem_vif.clk);
    env.sb.compare_memory();
    phase.drop_objection(this);
  endtask

  function void report_phase(uvm_phase phase);
    uvm_report_server rs = uvm_report_server::get_server();
    int errors = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (timed_out)
      `uvm_error("TEST", $sformatf("timeout after %0d cycles without a TOHOST write", cfg.max_cycles))
    else if (tohost_value != 1)
      `uvm_error("TEST", $sformatf("program reported failure: tohost=%0d (test %0d)",
                                   tohost_value, tohost_value >> 1))
    if (cfg.max_cpi > 0.0 && env.cov.retired > 0) begin
      real cpi = real'(env.cov.cyc) / real'(env.cov.retired);
      if (cpi > cfg.max_cpi)
        `uvm_error("PERF", $sformatf("CPI %.3f exceeds budget %.3f", cpi, cfg.max_cpi))
      else
        `uvm_info("PERF", $sformatf("CPI %.3f within budget %.3f", cpi, cfg.max_cpi), UVM_NONE)
    end
    errors = rs.get_severity_count(UVM_ERROR) + rs.get_severity_count(UVM_FATAL);
    if (errors == 0) `uvm_info("TEST", "*** TEST PASSED ***", UVM_NONE)
    else             `uvm_info("TEST", $sformatf("*** TEST FAILED *** (%0d errors)", errors), UVM_NONE)
  endfunction
endclass : rv_base_test


// Balanced instruction mix, no traps, ideal memory
class rv_smoke_test extends rv_base_test;
  `uvm_component_utils(rv_smoke_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.num_blocks = 40;
  endfunction
endclass

// Same mix, longer, with random wait states on both memories
class rv_rand_test extends rv_base_test;
  `uvm_component_utils(rv_rand_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.num_blocks     = 150;
    c.imem_stall_pct = 10;
    c.dmem_stall_pct = 15;
  endfunction
endclass

// Dense RAW dependencies: every operand reads a recent producer. Loads
// and ALU ops dominate so every forwarding path and the interlock fire.
class rv_hazard_test extends rv_base_test;
  `uvm_component_utils(rv_hazard_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.num_blocks = 150;
    c.hazard_pct = 90;
    c.w_load     = 25;
    c.w_branch   = 6;
    c.w_csr      = 6;
  endfunction
endclass

// Control-flow heavy: branches, jumps, loops and calls to train and
// confuse the BTB (taken/not-taken flips, aliasing, return targets).
class rv_branch_test extends rv_base_test;
  `uvm_component_utils(rv_branch_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.num_blocks = 150;
    c.w_branch   = 30;
    c.w_jal      = 6;
    c.w_jalr     = 6;
    c.loop_pct   = 40;
    c.call_pct   = 25;
    c.hazard_pct = 60;
  endfunction
endclass

// Every exception class, including traps in the shadow of mispredicted
// branches and back-to-back traps.
class rv_exception_test extends rv_base_test;
  `uvm_component_utils(rv_exception_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.num_blocks = 120;
    c.exc_pct    = 10;
    c.w_csr      = 6;
    c.w_branch   = 15;
  endfunction
endclass

// Zicsr: read/set/clear on every CSR, WARL fields, read-only CSR writes
class rv_csr_test extends rv_base_test;
  `uvm_component_utils(rv_csr_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.num_blocks = 100;
    c.w_csr      = 25;
    c.exc_pct    = 3;
    c.hazard_pct = 70;
  endfunction
endclass

// Heavy back-pressure: long wait-state bursts while hazards, redirects
// and traps are in flight. This is the test that finds stall bugs.
class rv_mem_stall_test extends rv_base_test;
  `uvm_component_utils(rv_mem_stall_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.num_blocks      = 150;
    c.imem_stall_pct  = 30;
    c.dmem_stall_pct  = 40;
    c.max_stall_burst = 6;
    c.hazard_pct      = 75;
    c.exc_pct         = 4;
    c.w_load          = 20;
    c.w_store         = 15;
  endfunction
endclass

// Everything at once
class rv_stress_test extends rv_base_test;
  `uvm_component_utils(rv_stress_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.num_blocks      = 250;
    c.hazard_pct      = 70;
    c.exc_pct         = 5;
    c.loop_pct        = 25;
    c.call_pct        = 15;
    c.w_csr           = 6;
    c.w_jalr          = 5;
    c.imem_stall_pct  = 15;
    c.dmem_stall_pct  = 25;
    c.max_stall_burst = 5;
  endfunction
endclass

// Directed: run a compiled ELF (riscv-tests, C programs) with +elf=<path>
class rv_elf_test extends rv_base_test;
  `uvm_component_utils(rv_elf_test)
  function new(string name, uvm_component parent); super.new(name, parent); endfunction
  virtual function void configure(rv_env_cfg c);
    c.max_cycles = 2_000_000;
  endfunction
endclass
