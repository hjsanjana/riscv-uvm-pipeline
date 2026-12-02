// -----------------------------------------------------------------------------
// rv_program - a memory image (address -> word) plus metadata
// rv_program_gen - builds a complete, always-terminating random program:
//
//   0x000 boot     : mtvec, data base, random initial register values
//   0x100 trap     : read mcause/mepc, skip the faulting instruction, mret
//   0x200 main     : num_blocks constrained-random blocks; some wrapped in
//                    counted loops, some ending in a call to a leaf function
//         epilogue : write 1 to TOHOST, spin
//         funcs    : leaf functions (random body, return through ra)
// -----------------------------------------------------------------------------
class rv_program extends uvm_object;
  `uvm_object_utils(rv_program)

  bit [31:0]   image[int unsigned];
  int unsigned entry  = BOOT_PC;
  int unsigned tohost = TOHOST;
  int unsigned n_insns;

  function new(string name = "rv_program");
    super.new(name);
  endfunction

  function void put(int unsigned addr, bit [31:0] w);
    image[addr] = w;
  endfunction
endclass : rv_program


class rv_program_gen extends uvm_object;
  `uvm_object_utils(rv_program_gen)

  rv_env_cfg   cfg;
  rv_program   prog;
  int unsigned pc;

  // Stats for the report
  int unsigned n_blocks, n_loops, n_calls;

  function new(string name = "rv_program_gen");
    super.new(name);
  endfunction

  local function void emit(bit [31:0] w);
    prog.put(pc, w);
    pc += 4;
    prog.n_insns++;
  endfunction

  local function void emit_li(int unsigned rd, bit [31:0] value);
    bit [31:0] hi = value + 32'h800;          // compensate addi sign-extension
    emit(encode(LUI,  rd, 0, 0, int'(hi[31:12])));
    emit(encode(ADDI, rd, rd, 0, int'({{20{value[11]}}, value[11:0]})));
  endfunction

  local function rv_instr_block new_block(bit in_func);
    rv_instr_block b = rv_instr_block::type_id::create("blk");
    int unsigned total;
    b.w_alu      = cfg.w_alu;    b.w_alu_imm = cfg.w_alu_imm; b.w_lui   = cfg.w_lui;
    b.w_load     = cfg.w_load;   b.w_store   = cfg.w_store;   b.w_branch = cfg.w_branch;
    b.w_jal      = cfg.w_jal;    b.w_csr     = cfg.w_csr;     b.w_fence = cfg.w_fence;
    b.w_jalr     = in_func ? 0 : cfg.w_jalr;   // functions must not clobber x27
    b.hazard_pct = cfg.hazard_pct;
    b.mem_window = cfg.mem_window;
    // Spend half the exception budget on explicit ECALL/EBREAK/ILLEGAL and
    // half on misaligned variants of ld/st/branches/jumps.
    total = b.w_alu + b.w_alu_imm + b.w_lui + b.w_load + b.w_store + b.w_branch +
            b.w_jal + b.w_jalr + b.w_csr + b.w_fence;
    b.w_exc   = (cfg.exc_pct == 0) ? 0 : (cfg.exc_pct * total) / (2 * (100 - cfg.exc_pct)) + 1;
    b.mis_pct = cfg.exc_pct;
    if (!b.randomize())
      `uvm_fatal("GEN", "instruction block randomisation failed")
    return b;
  endfunction

  local function void emit_block(rv_instr_block b);
    for (int i = 0; i < rv_instr_block::N; i++) emit(b.word(i));
  endfunction

  function rv_program build(rv_env_cfg c);
    int unsigned func_addr[$];
    int unsigned call_sites[$];
    int unsigned call_target_idx[$];
    int unsigned func_space;

    cfg  = c;
    prog = rv_program::type_id::create("prog");

    // ------------------------------------------------------------ boot
    pc = BOOT_PC;
    emit(encode(ADDI,  5, 0, 0, TRAP_VEC));
    emit(encode(CSRRW, 0, 5, 0, 0, CSR_MTVEC));
    emit_li(REG_DBASE, DATA_BASE);
    for (int r = 1; r < 32; r++) begin
      if (r inside {REG_DBASE}) continue;
      emit_li(r, $urandom);
    end
    emit(encode(JAL, 0, 0, 0, int'(MAIN_PC - pc)));
    if (pc > TRAP_VEC) `uvm_fatal("GEN", "boot code overflows into trap vector")

    // ------------------------------------------------------------ trap handler
    pc = TRAP_VEC;
    emit(encode(CSRRS, REG_SCR0, 0, 0, 0, CSR_MCAUSE));
    emit(encode(CSRRS, REG_SCR1, 0, 0, 0, CSR_MEPC));
    emit(encode(ADDI,  REG_SCR1, REG_SCR1, 0, 4));
    emit(encode(CSRRW, 0, REG_SCR1, 0, 0, CSR_MEPC));
    emit(encode(MRET,  0, 0, 0, 0));

    // ------------------------------------------------------------ main
    pc = MAIN_PC;
    for (int k = 0; k < cfg.num_blocks; k++) begin
      rv_instr_block b = new_block(0);
      bit is_loop = ($urandom_range(99) < cfg.loop_pct);
      bit is_call = ($urandom_range(99) < cfg.call_pct) && cfg.num_funcs > 0;
      int unsigned loop_top;

      if (is_loop) emit(encode(ADDI, REG_LOOP, 0, 0, $urandom_range(2, 6)));
      loop_top = pc;
      emit(encode(AUIPC, 27, 0, 0, 0));
      emit_block(b);
      if (is_call) begin
        call_sites.push_back(pc);
        call_target_idx.push_back($urandom_range(cfg.num_funcs - 1));
        emit(32'h0);                                 // patched below
        n_calls++;
      end
      if (is_loop) begin
        emit(encode(ADDI, REG_LOOP, REG_LOOP, 0, -1));
        emit(encode(BNE,  0, REG_LOOP, 0, int'(loop_top) - int'(pc)));
        n_loops++;
      end
      n_blocks++;
    end

    // ------------------------------------------------------------ epilogue
    emit_li(REG_SCR1, TOHOST);
    emit(encode(ADDI, REG_SCR0, 0, 0, 1));
    emit(encode(SW,   0, REG_SCR1, REG_SCR0, 0));
    emit(encode(JAL,  0, 0, 0, 0));                  // spin

    // ------------------------------------------------------------ leaf functions
    for (int f = 0; f < cfg.num_funcs; f++) begin
      rv_instr_block b = new_block(1);
      func_addr.push_back(pc);
      emit_block(b);
      emit(encode(JALR, 0, REG_RA, 0, 0));           // ret
    end

    foreach (call_sites[i])
      prog.put(call_sites[i], encode(JAL, REG_RA, 0, 0,
                                     int'(func_addr[call_target_idx[i]]) - int'(call_sites[i])));

    if (pc >= DATA_BASE - 2048)
      `uvm_fatal("GEN", $sformatf("program (%0d bytes) overlaps the data window", pc))

    // ------------------------------------------------------------ data region
    for (int unsigned a = DATA_BASE - 2048; a < DATA_BASE + 2048; a += 4)
      prog.put(a, $urandom);

    `uvm_info("GEN", $sformatf("generated %0d instructions: %0d blocks, %0d loops, %0d calls, %0d functions, %0d bytes",
                               prog.n_insns, n_blocks, n_loops, n_calls, cfg.num_funcs, pc), UVM_LOW)
    return prog;
  endfunction
endclass : rv_program_gen
