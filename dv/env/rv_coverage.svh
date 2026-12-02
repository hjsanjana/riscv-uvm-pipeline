// -----------------------------------------------------------------------------
// rv_coverage - functional coverage + performance counters
//
// Architectural coverage is sampled from the retirement stream; micro-
// architectural coverage (forwarding paths, interlocks, prediction outcomes,
// stall interactions) is sampled every cycle from white-box probes.
// -----------------------------------------------------------------------------
class rv_coverage extends uvm_subscriber #(rv_retire_txn);
  `uvm_component_utils(rv_coverage)

  virtual rv_probe_if vif;

  // ------------------------------------------------------------ retire-side samples
  rv_mn_e      mn;
  bit          trap;
  bit [31:0]   cause;
  bit          has_a, has_b;
  int unsigned dist_a, dist_b;
  rv_cls_e     prod_a, prod_b, cons;
  int unsigned lane_case;
  bit          ld_neg;
  int unsigned st_ld_dist;
  bit [11:0]   csr_addr;
  int unsigned csr_op;

  // RAW tracking: who last wrote each register
  bit              wr_valid [32];
  longint unsigned wr_order [32];
  rv_cls_e         wr_cls   [32];
  // Store tracking for memory RAW distance
  longint unsigned st_order [int unsigned];

  // ------------------------------------------------------------ probe-side samples
  bit       p_stall, p_lduse, p_redirect, p_trap, p_ifb;
  bit [1:0] p_fwd_a, p_fwd_b;
  bit       p_use_a, p_use_b, p_ex_valid;
  int       bp_case;

  // ------------------------------------------------------------ perf counters
  longint unsigned cyc, retired, c_stall, c_lduse, c_ifb, c_redirect, c_trap, c_cti;

  // ============================================================ covergroups
  covergroup cg_insn;
    option.per_instance = 1;
    cp_mn: coverpoint mn {
      bins rv32i[] = {[LUI:EBREAK]};
      bins mret    = {MRET};
      bins csr[]   = {[CSRRW:CSRRCI]};
      bins illegal = {ILLEGAL};
    }
    cp_trap: coverpoint cause iff (trap) {
      bins insn_misaligned  = {0};
      bins illegal          = {2};
      bins breakpoint       = {3};
      bins load_misaligned  = {4};
      bins store_misaligned = {6};
      bins ecall            = {11};
    }
  endgroup

  // Read-after-write distance x producer type, per source operand.
  // distance 1 = MEM->EX forward (or load-use interlock), 2 = WB->EX
  // forward, 3 = register-file write-before-read bypass.
  covergroup cg_raw;
    option.per_instance = 1;
    cp_dist_a: coverpoint dist_a iff (has_a) { bins d1 = {1}; bins d2 = {2}; bins d3 = {3}; }
    cp_prod_a: coverpoint prod_a iff (has_a) {
      bins alu  = {CLS_ALU, CLS_ALU_IMM};
      bins upper = {CLS_LUI};
      bins load = {CLS_LOAD};
      bins link = {CLS_JUMP};
      bins csr  = {CLS_CSR};
    }
    x_a: cross cp_dist_a, cp_prod_a;
    cp_dist_b: coverpoint dist_b iff (has_b) { bins d1 = {1}; bins d2 = {2}; bins d3 = {3}; }
    cp_prod_b: coverpoint prod_b iff (has_b) {
      bins alu  = {CLS_ALU, CLS_ALU_IMM};
      bins upper = {CLS_LUI};
      bins load = {CLS_LOAD};
      bins csr  = {CLS_CSR};
    }
    x_b: cross cp_dist_b, cp_prod_b;
    cp_consumer: coverpoint cons iff (has_a && dist_a == 1) {
      bins alu = {CLS_ALU, CLS_ALU_IMM}; bins branch = {CLS_BRANCH}; bins store = {CLS_STORE};
      bins csr = {CLS_CSR};
    }
  endgroup

  // Every load/store size at every legal byte offset (lane steering)
  covergroup cg_mem;
    option.per_instance = 1;
    cp_lane: coverpoint lane_case {
      bins lb[]  = {[0:3]};    bins lbu[] = {[4:7]};
      bins lh[]  = {8, 10};    bins lhu[] = {12, 14};   bins lw = {16};
      bins sb[]  = {[20:23]};  bins sh[]  = {24, 26};   bins sw = {28};
    }
    cp_sign: coverpoint ld_neg iff (lane_case < 16) { bins pos = {0}; bins neg = {1}; }
    cp_st_ld: coverpoint st_ld_dist iff (st_ld_dist != 0) {
      bins d1 = {1}; bins d2 = {2}; bins d3 = {3}; bins d4_8 = {[4:8]};
    }
  endgroup

  covergroup cg_csr;
    option.per_instance = 1;
    cp_addr: coverpoint csr_addr {
      bins mstatus = {CSR_MSTATUS}; bins misa = {CSR_MISA}; bins mtvec = {CSR_MTVEC};
      bins mscratch = {CSR_MSCRATCH}; bins mepc = {CSR_MEPC}; bins mcause = {CSR_MCAUSE};
      bins mtval = {CSR_MTVAL}; bins ro_id = {CSR_MVENDORID, CSR_MARCHID, CSR_MIMPID, CSR_MHARTID};
    }
    cp_op: coverpoint csr_op { bins rw = {1}; bins rs = {2}; bins rc = {3};
                               bins rwi = {5}; bins rsi = {6}; bins rci = {7}; }
  endgroup

  // Pipeline control: interlocks, forwarding paths and their interactions
  covergroup cg_pipe;
    option.per_instance = 1;
    cp_stall:    coverpoint p_stall    { bins on = {1}; }
    cp_lduse:    coverpoint p_lduse    { bins on = {1}; }
    cp_redirect: coverpoint p_redirect { bins on = {1}; }
    cp_trap:     coverpoint p_trap     { bins on = {1}; }
    cp_ifb:      coverpoint p_ifb      { bins on = {1}; }
    cp_fwd_a: coverpoint p_fwd_a iff (p_ex_valid && p_use_a) { bins rf = {0}; bins mem = {1}; bins wb = {2}; }
    cp_fwd_b: coverpoint p_fwd_b iff (p_ex_valid && p_use_b) { bins rf = {0}; bins mem = {1}; bins wb = {2}; }
    x_fwd: cross cp_fwd_a, cp_fwd_b;
    // Interactions that only random wait states can create
    x_stall_redirect: cross cp_stall, cp_redirect;
    // During a dmem stall MEM holds a load/store, which can never be a MEM
    // forwarding source - that combination is asserted unreachable in SVA
    // (a_no_mem_fwd_during_stall), so only RF and WB paths are goals here.
    cp_fwd_a_stall: coverpoint p_fwd_a iff (p_ex_valid && p_use_a && p_stall) { bins rf = {0}; bins wb = {2}; }
    x_trap_redirect:  cross cp_trap, cp_redirect;
    x_ifb_redirect:   cross cp_ifb, cp_redirect;
  endgroup

  // Branch prediction outcomes (sampled when a CTI leaves EX)
  covergroup cg_bp;
    option.per_instance = 1;
    cp_case: coverpoint bp_case {
      bins br_nt_correct    = {0};   // predicted not-taken, not taken
      bins br_nt_mispredict = {1};   // predicted taken, not taken
      bins br_t_mispredict  = {2};   // predicted not-taken, taken
      bins br_t_correct     = {3};   // predicted taken, taken
      bins jmp_btb_miss     = {6};   // jump not predicted
      bins jmp_btb_hit      = {7};   // jump predicted (target may still differ)
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_insn = new();
    cg_raw  = new();
    cg_mem  = new();
    cg_csr  = new();
    cg_pipe = new();
    cg_bp   = new();
  endfunction

  // ------------------------------------------------------------ retire stream
  function void write(rv_retire_txn t);
    bit [4:0]  rs1 = t.insn[19:15], rs2 = t.insn[24:20];
    rv_cls_e   c   = classify(t.insn);
    bit        r1, r2;
    int unsigned off;

    retired++;
    mn    = decode_mn(t.insn);
    trap  = t.trap;
    cause = t.trap_cause;
    cg_insn.sample();
    if (trap) return;

    // Which source registers does this instruction really read?
    r1 = !(c inside {CLS_LUI, CLS_FENCE, CLS_SYSTEM}) && !(mn == JAL) &&
         !(mn inside {CSRRWI, CSRRSI, CSRRCI});
    r2 = c inside {CLS_ALU, CLS_STORE, CLS_BRANCH};
    cons   = c;
    has_a  = r1 && rs1 != 0 && wr_valid[rs1];
    has_b  = r2 && rs2 != 0 && wr_valid[rs2];
    dist_a = has_a ? int'(t.order - wr_order[rs1]) : 0;
    dist_b = has_b ? int'(t.order - wr_order[rs2]) : 0;
    prod_a = has_a ? wr_cls[rs1] : CLS_ALU;
    prod_b = has_b ? wr_cls[rs2] : CLS_ALU;
    cg_raw.sample();

    if (t.mem_rmask || t.mem_wmask) begin
      bit [3:0] m = t.mem_rmask | t.mem_wmask;
      int kind;
      off = m[0] ? 0 : m[1] ? 1 : m[2] ? 2 : 3;
      case (mn)
        LB: kind = 0;  LBU: kind = 1; LH: kind = 2; LHU: kind = 3; LW: kind = 4;
        SB: kind = 5;  SH:  kind = 6; default: kind = 7;
      endcase
      lane_case = kind * 4 + off;
      ld_neg    = (mn == LB) ? t.mem_rdata[8*off + 7] :
                  (mn == LH) ? t.mem_rdata[8*off + 15] : 1'b0;
      st_ld_dist = 0;
      if (t.mem_rmask && st_order.exists(t.mem_addr))
        st_ld_dist = int'(t.order - st_order[t.mem_addr]);
      if (t.mem_wmask) st_order[t.mem_addr] = t.order;
      cg_mem.sample();
    end

    if (c == CLS_CSR) begin
      csr_addr = t.insn[31:20];
      csr_op   = t.insn[14:12];
      cg_csr.sample();
    end

    if (t.rd_addr != 0) begin
      wr_valid[t.rd_addr] = 1;
      wr_order[t.rd_addr] = t.order;
      wr_cls[t.rd_addr]   = c;
    end
  endfunction

  // ------------------------------------------------------------ per-cycle probes
  task run_phase(uvm_phase phase);
    forever begin
      @(vif.mon_cb);
      if (!vif.mon_cb.rst_n) continue;
      cyc++;
      p_stall    = vif.mon_cb.stall_all;
      p_lduse    = vif.mon_cb.ld_use;
      p_redirect = vif.mon_cb.ex_redirect;
      p_trap     = vif.mon_cb.flush_trap;
      p_ifb      = vif.mon_cb.if_bubble;
      p_fwd_a    = vif.mon_cb.fwd_a_sel;
      p_fwd_b    = vif.mon_cb.fwd_b_sel;
      p_use_a    = vif.mon_cb.ex_uses_rs1;
      p_use_b    = vif.mon_cb.ex_uses_rs2;
      p_ex_valid = vif.mon_cb.ex_valid;
      cg_pipe.sample();

      if (p_stall)                            c_stall++;
      if (p_lduse && !p_stall)                c_lduse++;
      if (p_ifb && !p_stall)                  c_ifb++;
      if (p_redirect && !p_stall && !p_trap)  c_redirect++;
      if (p_trap)                             c_trap++;

      if (p_ex_valid && !p_stall && !p_trap &&
          (vif.mon_cb.ex_is_branch || vif.mon_cb.ex_is_jump)) begin
        c_cti++;
        if (!vif.mon_cb.ex_is_jump)
          bp_case = vif.mon_cb.ex_take ? (vif.mon_cb.ex_pred_taken ? 3 : 2)
                                       : (vif.mon_cb.ex_pred_taken ? 1 : 0);
        else
          bp_case = vif.mon_cb.ex_pred_taken ? 7 : 6;
        cg_bp.sample();
      end
    end
  endtask

  function void report_phase(uvm_phase phase);
    real cpi = retired ? real'(cyc) / real'(retired) : 0.0;
    `uvm_info("COVERAGE", $sformatf({"\n  cg_insn %6.2f%%\n  cg_raw  %6.2f%%\n  cg_mem  %6.2f%%",
                                      "\n  cg_csr  %6.2f%%\n  cg_pipe %6.2f%%\n  cg_bp   %6.2f%%"},
                                     cg_insn.get_coverage(), cg_raw.get_coverage(),
                                     cg_mem.get_coverage(),  cg_csr.get_coverage(),
                                     cg_pipe.get_coverage(), cg_bp.get_coverage()),
              UVM_NONE)
    `uvm_info("PERF", $sformatf({"\n  cycles %0d  retired %0d  CPI %.3f",
                                  "\n  dmem stall cycles   %0d (%.1f%%)",
                                  "\n  load-use bubbles    %0d (%.1f%%)",
                                  "\n  fetch bubbles       %0d (%.1f%%)",
                                  "\n  mispredict redirects %0d (%.1f%% of %0d CTIs)",
                                  "\n  trap flushes        %0d"},
                                 cyc, retired, cpi,
                                 c_stall, 100.0 * c_stall / (cyc ? cyc : 1),
                                 c_lduse, 100.0 * c_lduse / (cyc ? cyc : 1),
                                 c_ifb,   100.0 * c_ifb   / (cyc ? cyc : 1),
                                 c_redirect, 100.0 * c_redirect / (c_cti ? c_cti : 1), c_cti,
                                 c_trap), UVM_NONE)
  endfunction
endclass : rv_coverage
