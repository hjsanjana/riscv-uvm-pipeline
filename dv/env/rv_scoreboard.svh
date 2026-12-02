// -----------------------------------------------------------------------------
// rv_scoreboard - lock-step comparison against the C++ golden model (DPI-C)
//
// For every instruction the RTL retires, the model executes exactly one
// instruction and all architectural effects are compared field by field:
// PC, encoding, next PC, trap + cause, rd + value, memory address / byte
// masks / data. On a mismatch the last HISTORY instructions are printed with
// disassembly, which usually pinpoints the bug without opening a waveform.
//
// At the end of the test the full RAM image of the RTL memory model is
// compared against the model's memory, catching stray writes that never
// appear on the retirement port (e.g. a squashed wrong-path store).
// -----------------------------------------------------------------------------
class rv_scoreboard extends uvm_subscriber #(rv_retire_txn);
  `uvm_component_utils(rv_scoreboard)

  localparam int HISTORY = 12;

  chandle           iss;
  rv_env_cfg        cfg;
  virtual rv_mem_if mem_vif;

  longint unsigned  n_checked;
  int unsigned      n_mismatch;
  int unsigned      n_traps;
  rv_retire_txn     history[$];

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    iss = rvgm_new(BOOT_PC);
  endfunction

  // Load an image into both the model and the RTL memory
  function void load_word(int unsigned addr, bit [31:0] data);
    rvgm_mem_write(iss, addr, data, 4'hF);
    mem_vif.bd_write(addr, data);
  endfunction

  function void reset_model(int unsigned pc);
    rvgm_reset(iss, pc);
  endfunction

  local function string field(string name, bit [31:0] exp_v, bit [31:0] act_v);
    if (exp_v == act_v) return "";
    return $sformatf("\n    %-10s expected %08h  actual %08h", name, exp_v, act_v);
  endfunction

  function void write(rv_retire_txn t);
    int unsigned pc, insn, npc, cause, rd, rdv, ma, rm, wm, mr, mw;
    bit          trap;
    string       diff;

    rvgm_step(iss, pc, insn, npc, trap, cause, rd, rdv, ma, rm, wm, mr, mw);
    n_checked++;
    if (t.trap) n_traps++;

    diff = {field("pc",        pc,    t.pc_rdata),
            field("insn",      insn,  t.insn),
            field("next_pc",   npc,   t.pc_wdata),
            field("trap",      trap,  t.trap),
            field("cause",     cause, t.trap_cause),
            field("rd",        rd,    t.rd_addr),
            field("rd_wdata",  rdv,   t.rd_wdata),
            field("mem_addr",  ma,    t.mem_addr),
            field("mem_rmask", rm,    t.mem_rmask),
            field("mem_wmask", wm,    t.mem_wmask),
            field("mem_rdata", mr,    t.mem_rdata),
            field("mem_wdata", mw,    t.mem_wdata)};

    history.push_back(t);
    if (history.size() > HISTORY) void'(history.pop_front());

    if (cfg.trace_en) `uvm_info("TRACE", t.convert2string(), UVM_NONE)

    if (diff != "") begin
      string h = "";
      n_mismatch++;
      foreach (history[i])
        h = {h, $sformatf("\n    %s %s", (i == history.size() - 1) ? ">>" : "  ",
                          history[i].convert2string())};
      `uvm_error("LOCKSTEP", $sformatf({"RTL/model mismatch at retire #%0d (cycle %0d), ",
                                         "pc=%08h %s%s\n  last %0d retired:%s"},
                                        t.order, t.cycle, t.pc_rdata,
                                        rvgm_disasm(t.insn, t.pc_rdata), diff,
                                        history.size(), h))
      if (n_mismatch >= cfg.max_mismatches)
        `uvm_fatal("LOCKSTEP", "stopping after first mismatch (+max_mismatches=N to continue)")
    end
  endfunction

  // End-of-test memory image comparison (RTL RAM vs model memory)
  function void compare_memory();
    int unsigned bad = 0;
    for (int unsigned a = RAM_BASE; a < RAM_BASE + RAM_BYTES; a += 4) begin
      bit [31:0] exp_v = rvgm_mem_read(iss, a);
      bit [31:0] act_v = mem_vif.bd_read(a);
      if (exp_v != act_v) begin
        if (bad < 8)
          `uvm_error("MEMCMP", $sformatf("RAM[%08h] expected %08h actual %08h", a, exp_v, act_v))
        bad++;
      end
    end
    if (bad) `uvm_error("MEMCMP", $sformatf("%0d words differ between RTL memory and model", bad))
    else     `uvm_info("MEMCMP", $sformatf("RAM image matches the model (%0d KiB)", RAM_BYTES / 1024), UVM_LOW)
  endfunction

  function void report_phase(uvm_phase phase);
    `uvm_info("LOCKSTEP", $sformatf("%0d instructions compared, %0d traps, %0d mismatches",
                                    n_checked, n_traps, n_mismatch), UVM_NONE)
  endfunction

  function void final_phase(uvm_phase phase);
    if (iss != null) rvgm_free(iss);
    iss = null;
  endfunction
endclass : rv_scoreboard
