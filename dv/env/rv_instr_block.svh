// -----------------------------------------------------------------------------
// rv_instr_block - 16 instructions randomised together in ONE solver call.
//
// Randomising a block (instead of one instruction at a time) lets the
// constraints express relationships *between* instructions:
//   * RAW hazards: dep_a/dep_b = k forces rs1/rs2 to read rd of the
//     instruction k slots earlier (k = 1..3 covers every forwarding path,
//     the load-use interlock and the register-file bypass)
//   * control flow: every branch/JAL/JALR target is forward and stays inside
//     the block, so generated programs always terminate (loops are built
//     structurally around blocks with a dedicated counter register)
//
// Emitted layout (see rv_program_gen):   auipc x27, 0      <- block base
//                                         body[0 .. N-1]    <- this class
//                                         [optional call / loop latch]
// x27 holds the block base so JALR targets are computable without having to
// forbid branches from landing between an AUIPC/JALR pair.
// -----------------------------------------------------------------------------
class rv_instr_block extends uvm_object;
  `uvm_object_utils(rv_instr_block)

  localparam int N = 16;

  // ------------------------------------------------------------ knobs
  int unsigned w_alu = 20, w_alu_imm = 20, w_lui = 4, w_load = 12, w_store = 10,
               w_branch = 12, w_jal = 3, w_jalr = 3, w_csr = 3, w_fence = 1, w_exc = 0;
  int unsigned hazard_pct = 50;
  int unsigned mis_pct    = 0;      // % of ld/st/cti that take the trapping variant
  int          mem_window = 256;

  // ------------------------------------------------------------ random fields
  rand rv_mn_e        mn   [N];
  rand bit [4:0]      rd   [N];
  rand bit [4:0]      rs1  [N];
  rand bit [4:0]      rs2  [N];
  rand int            imm  [N];
  rand bit [11:0]     csr  [N];
  bit [1:0]           dep_a[N];    // chosen in pre_randomize()
  bit [1:0]           dep_b[N];
  bit                 based[N];    // ld/st base computed by the previous insn
  rand bit            mis  [N];

  // ------------------------------------------------------------ instruction mix
  constraint c_mix {
    foreach (mn[i]) {
      mn[i] dist { [LUI:AUIPC]    :/ w_lui,
                   JAL            := w_jal,
                   JALR           := w_jalr,
                   [BEQ:BGEU]     :/ w_branch,
                   [LB:LHU]       :/ w_load,
                   [SB:SW]        :/ w_store,
                   [ADDI:SRAI]    :/ w_alu_imm,
                   [ADD:AND_]     :/ w_alu,
                   FENCE          := w_fence,
                   [ECALL:EBREAK] :/ w_exc,
                   ILLEGAL        := w_exc,
                   [CSRRW:CSRRCI] :/ w_csr };
      mn[i] != MRET;
      if (w_exc == 0) !(mn[i] inside {ECALL, EBREAK, ILLEGAL});
    }
  }

  // ------------------------------------------------------------ registers
  // x1 = ra, x27 = block base, x28/x29 = trap handler, x30 = data base,
  // x31 = loop counter: never destinations of random instructions.
  // x0 is allowed occasionally: writes to x0 must be dropped AND must not
  // be forwarded, a classic pipeline corner case.
  constraint c_rd {
    foreach (rd[i]) rd[i] dist { 0 := 3, [2:26] :/ 97 };
  }

  constraint c_mis {
    foreach (mis[i]) mis[i] dist { 1 := mis_pct, 0 := 100 - mis_pct };
  }

  // ------------------------------------------------------------ RAW hazards
  // The dependency *pattern* (which operand reads which earlier rd) is drawn
  // in pre_randomize(); the solver then satisfies it together with all other
  // constraints. Drawing it inside the solver as a dist works too but costs
  // ~2.5x more solver time for the same distribution.
  // Operands whose base register is fixed (ld/st base, JALR base, CSR reads
  // that must use x0) are exempt.
  constraint c_dep {
    foreach (rs1[i]) {
      if (!(mn[i] inside {[LB:SW], JALR}) && !(i < N - 1 && based[i+1]) &&
          !(mn[i] inside {[CSRRW:CSRRCI]} && (csr[i] == CSR_MTVEC || csr[i][11:10] == 2'b11))) {
        if (dep_a[i] == 1 && i >= 1) rs1[i] == rd[i-1];
        if (dep_a[i] == 2 && i >= 2) rs1[i] == rd[i-2];
        if (dep_a[i] == 3 && i >= 3) rs1[i] == rd[i-3];
      }
      if (dep_b[i] == 1 && i >= 1) rs2[i] == rd[i-1];
      if (dep_b[i] == 2 && i >= 2) rs2[i] == rd[i-2];
      if (dep_b[i] == 3 && i >= 3) rs2[i] == rd[i-3];
    }
  }

  function void pre_randomize();
    foreach (dep_a[i]) begin
      dep_a[i] = ($urandom_range(99) < hazard_pct) ? 2'($urandom_range(1, (i < 3) ? i : 3)) : 2'd0;
      dep_b[i] = ($urandom_range(99) < hazard_pct) ? 2'($urandom_range(1, (i < 3) ? i : 3)) : 2'd0;
      if (i == 0) begin dep_a[i] = 0; dep_b[i] = 0; end
      based[i] = (i >= 1) ? (($urandom_range(99) < hazard_pct / 5) && !based[i-1]) : 1'b0;
    end
  endfunction

  // ------------------------------------------------------------ immediates
  constraint c_imm {
    foreach (mn[i]) {
      if (mn[i] inside {LUI, AUIPC})                  imm[i] inside {[0:20'hFFFFF]};
      if (mn[i] inside {ADDI, SLTI, SLTIU, XORI, ORI, ANDI})
                                                      imm[i] inside {[-2048:2047]};
      if (mn[i] inside {SLLI, SRLI, SRAI})            imm[i] inside {[0:31]};
    }
  }

  // ------------------------------------------------------------ loads / stores
  // Addresses are x30 + imm inside a small window so loads frequently hit
  // recently stored locations (store->load ordering). Loads may also read
  // the code region through x0. Stores only ever use x30 (no self-modifying
  // code).
  constraint c_mem {
    foreach (mn[i]) {
      if (mn[i] inside {[LB:LHU]}) {
        if (based[i] && i >= 1) rs1[i] == rd[i-1];
        else                    rs1[i] dist { REG_DBASE := 90, 0 := 10 };
        if (rs1[i] == REG_DBASE || based[i]) imm[i] inside {[-mem_window : mem_window - 1]};
        if (rs1[i] == 0)         imm[i] inside {[0:2047]};
      }
      if (mn[i] inside {[SB:SW]}) {
        if (based[i] && i >= 1) rs1[i] == rd[i-1];
        else                    rs1[i] == REG_DBASE;
        imm[i] inside {[-mem_window : mem_window - 1]};
      }
      // Derived base: the previous instruction is `addi rX, x30, k` so the
      // address depends on a distance-1 RAW hazard yet stays in the window.
      if (i >= 1 && based[i] && mn[i] inside {[LB:SW]}) {
        mn[i-1] == ADDI; rs1[i-1] == REG_DBASE; rd[i-1] != 0;
        imm[i-1] inside {[-64:64]}; imm[i-1][1:0] == 2'b00;
      }
      if (mn[i] inside {LH, LHU, SH}) imm[i][0] == mis[i];
      if (mn[i] inside {LW, SW})      (imm[i][1:0] != 2'b00) == mis[i];
    }
  }

  // ------------------------------------------------------------ control flow
  // Branch/JAL at body[i] -> body[t], i < t <= N   (N = first slot after body)
  // JALR rs1 = x27 = address of the AUIPC just before body[0], so
  // body[t] = x27 + 4*(t+1).
  constraint c_cti {
    foreach (mn[i]) {
      if (mn[i] inside {[BEQ:BGEU], JAL}) {
        if (!mis[i]) { imm[i] inside {[4 : 4*(N-i)]};  imm[i][1:0] == 2'b00; }
        else         { imm[i] inside {[2 : 62]};       imm[i][1:0] == 2'b10; }
      }
      if (mn[i] == JALR) {
        rs1[i] == 27;
        if (!mis[i]) { imm[i] inside {[4*(i+2) : 4*(N+1) + 1]}; imm[i][1] == 1'b0; }
        else         { imm[i] inside {[6 : 63]};                imm[i][1] == 1'b1; }
      }
    }
  }

  // ------------------------------------------------------------ CSRs
  // Writes are allowed to scratch / status / trap-info CSRs. The trap vector
  // is only ever read. Read-only CSRs are only written when a trap is wanted.
  constraint c_csr {
    foreach (mn[i]) {
      if (mn[i] inside {[CSRRW:CSRRCI]}) {
        csr[i] inside {CSR_MSCRATCH, CSR_MSTATUS, CSR_MCAUSE, CSR_MTVAL, CSR_MEPC,
                       CSR_MISA, CSR_MTVEC, CSR_MHARTID, CSR_MVENDORID, CSR_MARCHID,
                       CSR_MIMPID};
        if (csr[i] == CSR_MTVEC) {
          mn[i] inside {CSRRS, CSRRC, CSRRSI, CSRRCI};
          rs1[i] == 0;
        }
        if (csr[i][11:10] == 2'b11) {
          if (!mis[i]) { mn[i] inside {CSRRS, CSRRC, CSRRSI, CSRRCI}; rs1[i] == 0; }
          else         { mn[i] inside {CSRRW, CSRRWI}; }
        }
      }
    }
  }

  function new(string name = "rv_instr_block");
    super.new(name);
  endfunction

  // Encode body[i]; ILLEGAL picks a word from the illegal-encoding pool.
  function bit [31:0] word(int i);
    if (mn[i] == ILLEGAL) return illegal_word($urandom);
    return encode(mn[i], rd[i], rs1[i], rs2[i], imm[i], csr[i]);
  endfunction
endclass : rv_instr_block
