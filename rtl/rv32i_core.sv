// -----------------------------------------------------------------------------
// rv32i_core.sv - 5-stage in-order RV32I + Zicsr pipeline (IF ID EX MEM WB)
//
//  * Full forwarding  : EX <- MEM (ALU / link results), EX <- WB (all results)
//                       ID <- WB via write-before-read register file bypass
//  * Interlock        : 1-cycle load-use / CSR-use stall (results made in MEM)
//  * Branch prediction: 16-entry BTB + 2-bit counters in IF, resolved in EX,
//                       2-cycle redirect penalty on mispredict
//  * Precise traps    : exceptions are tagged where they are detected (ID/EX)
//                       and taken in MEM, the single commit point. Everything
//                       younger is flushed; nothing older is lost.
//  * Memory interfaces: single-cycle combinational read with a ready signal.
//                       !imem_ready -> fetch bubble, !dmem_ready -> freeze the
//                       pipeline. The UVM memory agent randomises both.
//  * RVFI-style retirement trace from WB for lock-step comparison.
// -----------------------------------------------------------------------------
module rv32i_core
  import rv32i_pkg::*;
#(
  parameter logic [31:0] RESET_PC    = 32'h0000_0000,
  parameter int unsigned BTB_ENTRIES = 16,
  parameter bit          BP_ENABLE   = 1'b1
) (
  input  logic        clk,
  input  logic        rst_n,

  // Instruction memory
  output logic        imem_req,
  output logic [31:0] imem_addr,
  input  logic [31:0] imem_rdata,
  input  logic        imem_ready,

  // Data memory
  output logic        dmem_req,
  output logic        dmem_we,
  output logic [31:0] dmem_addr,
  output logic [31:0] dmem_wdata,
  output logic [3:0]  dmem_wstrb,
  input  logic [31:0] dmem_rdata,
  input  logic        dmem_ready,

  // Retirement trace (RVFI subset + trap cause)
  output logic        rvfi_valid,
  output logic [63:0] rvfi_order,
  output logic [31:0] rvfi_insn,
  output logic        rvfi_trap,
  output logic [31:0] rvfi_trap_cause,
  output logic [31:0] rvfi_pc_rdata,
  output logic [31:0] rvfi_pc_wdata,
  output logic [4:0]  rvfi_rd_addr,
  output logic [31:0] rvfi_rd_wdata,
  output logic [31:0] rvfi_mem_addr,
  output logic [3:0]  rvfi_mem_rmask,
  output logic [3:0]  rvfi_mem_wmask,
  output logic [31:0] rvfi_mem_rdata,
  output logic [31:0] rvfi_mem_wdata
);

  // ===========================================================================
  // Pipeline registers
  // ===========================================================================
  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] insn;
    logic [31:0] pred_npc;
  } if_id_t;

  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] insn;
    logic [31:0] pred_npc;
    ctrl_t       ctrl;
    logic [4:0]  rs1;
    logic [4:0]  rs2;
    logic [4:0]  rd;
    logic [31:0] rs1_val;
    logic [31:0] rs2_val;
  } id_ex_t;

  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] insn;
    ctrl_t       ctrl;
    logic [4:0]  rd;
    logic [31:0] alu_res;     // ALU result / effective address
    logic [31:0] store_val;   // forwarded rs2
    logic [31:0] csr_src;     // forwarded rs1 or zimm
    logic [31:0] npc;         // architecturally correct next PC
    logic        exc;
    logic [31:0] exc_cause;
    logic [31:0] exc_tval;
  } ex_mem_t;

  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] insn;
    logic [31:0] npc;
    logic        rd_we;
    logic [4:0]  rd;
    logic [31:0] result;
    logic        trap;
    logic [31:0] trap_cause;
    logic [31:0] mem_addr;
    logic [3:0]  mem_rmask;
    logic [3:0]  mem_wmask;
    logic [31:0] mem_rdata;
    logic [31:0] mem_wdata;
  } mem_wb_t;

  if_id_t  ifid_q;
  id_ex_t  idex_q;
  ex_mem_t exmem_q;
  mem_wb_t memwb_q;
  logic [31:0] pc_q;

  // Global pipeline control (named so DV can probe them)
  logic stall_all;     // data memory not ready: freeze IF..MEM
  logic ld_use;        // load/CSR-use interlock: hold IF/ID, bubble into EX
  logic ex_redirect;   // misprediction resolved in EX
  logic mem_trap;      // exception committing in MEM
  logic mem_mret;      // MRET committing in MEM
  logic flush_trap;    // mem_trap | mem_mret

  // ===========================================================================
  // IF
  // ===========================================================================
  logic        bp_taken;
  logic [31:0] bp_target;
  logic [31:0] if_pred_npc;

  assign imem_req    = 1'b1;
  assign imem_addr   = pc_q;
  assign if_pred_npc = bp_taken ? bp_target : pc_q + 32'd4;

  // ===========================================================================
  // ID
  // ===========================================================================
  ctrl_t       id_ctrl;
  logic [4:0]  id_rs1, id_rs2, id_rd;
  logic [31:0] id_rs1_val, id_rs2_val;

  assign id_rs1 = ifid_q.insn[19:15];
  assign id_rs2 = ifid_q.insn[24:20];
  assign id_rd  = ifid_q.insn[11:7];

  rv32i_decode u_decode (.insn(ifid_q.insn), .ctrl(id_ctrl));

  logic        wb_we;
  assign wb_we = memwb_q.valid && memwb_q.rd_we;

  rv32i_regfile u_rf (
    .clk, .rst_n,
    .raddr1 (id_rs1), .rdata1 (id_rs1_val),
    .raddr2 (id_rs2), .rdata2 (id_rs2_val),
    .we     (wb_we),  .waddr  (memwb_q.rd), .wdata (memwb_q.result)
  );

  // Load-use / CSR-use interlock: producer in EX makes its value in MEM.
  logic ex_late;
  assign ex_late = idex_q.valid && idex_q.ctrl.rd_we &&
                   (idex_q.ctrl.wb_sel == WB_MEM || idex_q.ctrl.wb_sel == WB_CSR);
  assign ld_use  = ifid_q.valid && ex_late &&
                   ((id_ctrl.uses_rs1 && id_rs1 == idex_q.rd) ||
                    (id_ctrl.uses_rs2 && id_rs2 == idex_q.rd));

  // ===========================================================================
  // EX
  // ===========================================================================
  // Forwarding network. 2'd0 = register file, 2'd1 = MEM, 2'd2 = WB
  logic        mem_fwd_ok;
  logic [31:0] mem_fwd_val;
  logic [1:0]  fwd_a_sel, fwd_b_sel;
  logic [31:0] fwd_a, fwd_b;

  assign mem_fwd_ok  = exmem_q.valid && exmem_q.ctrl.rd_we && !exmem_q.exc &&
                       (exmem_q.ctrl.wb_sel == WB_ALU || exmem_q.ctrl.wb_sel == WB_PC4);
  assign mem_fwd_val = (exmem_q.ctrl.wb_sel == WB_PC4) ? exmem_q.pc + 32'd4 : exmem_q.alu_res;

  always_comb begin
    if (mem_fwd_ok && exmem_q.rd == idex_q.rs1)  fwd_a_sel = 2'd1;
    else if (wb_we && memwb_q.rd == idex_q.rs1)  fwd_a_sel = 2'd2;
    else                                         fwd_a_sel = 2'd0;

    if (mem_fwd_ok && exmem_q.rd == idex_q.rs2)  fwd_b_sel = 2'd1;
    else if (wb_we && memwb_q.rd == idex_q.rs2)  fwd_b_sel = 2'd2;
    else                                         fwd_b_sel = 2'd0;
  end

  always_comb begin
    unique case (fwd_a_sel)
      2'd1:    fwd_a = mem_fwd_val;
      2'd2:    fwd_a = memwb_q.result;
      default: fwd_a = idex_q.rs1_val;
    endcase
    unique case (fwd_b_sel)
      2'd1:    fwd_b = mem_fwd_val;
      2'd2:    fwd_b = memwb_q.result;
      default: fwd_b = idex_q.rs2_val;
    endcase
  end

  logic [31:0] alu_a, alu_b, ex_alu_res;
  assign alu_a = idex_q.ctrl.a_is_zero ? 32'd0 :
                 idex_q.ctrl.a_is_pc   ? idex_q.pc : fwd_a;
  assign alu_b = idex_q.ctrl.b_is_imm  ? idex_q.ctrl.imm : fwd_b;

  rv32i_alu u_alu (.op(idex_q.ctrl.alu_op), .a(alu_a), .b(alu_b), .y(ex_alu_res));

  logic ex_cmp_taken;
  rv32i_branch_cmp u_bcmp (.funct3(idex_q.ctrl.funct3), .a(fwd_a), .b(fwd_b), .taken(ex_cmp_taken));

  logic        ex_is_cti, ex_take;
  logic [31:0] ex_target, ex_npc;
  assign ex_is_cti = idex_q.ctrl.is_branch | idex_q.ctrl.is_jal | idex_q.ctrl.is_jalr;
  assign ex_take   = idex_q.ctrl.is_jal | idex_q.ctrl.is_jalr |
                     (idex_q.ctrl.is_branch & ex_cmp_taken);
  assign ex_target = idex_q.ctrl.is_jalr ? ((fwd_a + idex_q.ctrl.imm) & ~32'd1)
                                         : (idex_q.pc + idex_q.ctrl.imm);
  assign ex_npc    = ex_take ? ex_target : idex_q.pc + 32'd4;

  // EX-detected exceptions
  logic ex_mis_ld, ex_mis_st, ex_mis_jmp, ex_exc;
  logic [31:0] ex_exc_cause, ex_exc_tval;
  logic        ex_addr_mis;
  always_comb begin
    unique case (idex_q.ctrl.funct3[1:0])
      2'b01:   ex_addr_mis = ex_alu_res[0];
      2'b10:   ex_addr_mis = |ex_alu_res[1:0];
      default: ex_addr_mis = 1'b0;
    endcase
  end
  assign ex_mis_ld  = idex_q.ctrl.is_load  && ex_addr_mis;
  assign ex_mis_st  = idex_q.ctrl.is_store && ex_addr_mis;
  assign ex_mis_jmp = ex_take && ex_target[1];
  assign ex_exc     = idex_q.ctrl.exc | ex_mis_ld | ex_mis_st | ex_mis_jmp;

  always_comb begin
    if (idex_q.ctrl.exc) begin
      ex_exc_cause = idex_q.ctrl.exc_cause;
      ex_exc_tval  = (idex_q.ctrl.exc_cause == EXC_ILLEGAL_INSN) ? idex_q.insn : 32'd0;
    end else if (ex_mis_jmp) begin
      ex_exc_cause = EXC_INSN_MISALIGNED;  ex_exc_tval = ex_target;
    end else if (ex_mis_ld) begin
      ex_exc_cause = EXC_LOAD_MISALIGNED;  ex_exc_tval = ex_alu_res;
    end else begin
      ex_exc_cause = EXC_STORE_MISALIGNED; ex_exc_tval = ex_alu_res;
    end
  end

  assign ex_redirect = idex_q.valid && !ex_exc && (ex_npc != idex_q.pred_npc);

  rv32i_bpu #(.ENTRIES(BTB_ENTRIES), .ENABLE(BP_ENABLE)) u_bpu (
    .clk, .rst_n,
    .if_pc       (pc_q),
    .pred_taken  (bp_taken),
    .pred_target (bp_target),
    .upd_valid   (idex_q.valid && ex_is_cti && !ex_exc && !stall_all && !flush_trap),
    .upd_pc      (idex_q.pc),
    .upd_taken   (ex_take),
    .upd_target  (ex_target)
  );

  // ===========================================================================
  // MEM  (single commit point: memory, CSRs, traps)
  // ===========================================================================
  logic        mem_dreq;
  logic [1:0]  mem_off;
  logic [3:0]  mem_bmask;
  logic [31:0] mem_load_val;
  logic [31:0] csr_rdata, csr_mtvec, csr_mepc;

  assign mem_trap   = exmem_q.valid && exmem_q.exc;
  assign mem_mret   = exmem_q.valid && !exmem_q.exc && exmem_q.ctrl.is_mret;
  assign flush_trap = mem_trap | mem_mret;
  assign mem_dreq   = exmem_q.valid && !exmem_q.exc &&
                      (exmem_q.ctrl.is_load || exmem_q.ctrl.is_store);
  assign stall_all  = mem_dreq && !dmem_ready;
  assign mem_off    = exmem_q.alu_res[1:0];

  always_comb begin
    unique case (exmem_q.ctrl.funct3[1:0])
      2'b00:   mem_bmask = 4'b0001 << mem_off;
      2'b01:   mem_bmask = 4'b0011 << mem_off;
      default: mem_bmask = 4'b1111;
    endcase
  end

  assign dmem_req   = mem_dreq;
  assign dmem_we    = exmem_q.ctrl.is_store;
  assign dmem_addr  = {exmem_q.alu_res[31:2], 2'b00};
  assign dmem_wstrb = exmem_q.ctrl.is_store ? mem_bmask : 4'b0000;
  always_comb begin
    unique case (exmem_q.ctrl.funct3[1:0])
      2'b00:   dmem_wdata = {4{exmem_q.store_val[7:0]}};
      2'b01:   dmem_wdata = {2{exmem_q.store_val[15:0]}};
      default: dmem_wdata = exmem_q.store_val;
    endcase
  end

  logic [31:0] ld_shifted_unused_hi;   // upper half unused: at most a halfword is extracted
  logic [15:0] ld_shifted;
  assign ld_shifted_unused_hi = dmem_rdata >> {mem_off, 3'b000};
  assign ld_shifted   = ld_shifted_unused_hi[15:0];
  always_comb begin
    unique case (exmem_q.ctrl.funct3)
      3'b000:  mem_load_val = {{24{ld_shifted[7]}},  ld_shifted[7:0]};   // LB
      3'b001:  mem_load_val = {{16{ld_shifted[15]}}, ld_shifted[15:0]};  // LH
      3'b100:  mem_load_val = {24'b0, ld_shifted[7:0]};                  // LBU
      3'b101:  mem_load_val = {16'b0, ld_shifted[15:0]};                 // LHU
      default: mem_load_val = dmem_rdata;                                 // LW
    endcase
  end

  rv32i_csr u_csr (
    .clk, .rst_n,
    .csr_en     (exmem_q.valid && !exmem_q.exc && exmem_q.ctrl.csr_op != CSR_NONE),
    .csr_op     (exmem_q.ctrl.csr_op),
    .csr_wr     (exmem_q.ctrl.csr_wr),
    .csr_addr   (exmem_q.insn[31:20]),
    .csr_src    (exmem_q.csr_src),
    .csr_rdata  (csr_rdata),
    .trap       (mem_trap),
    .trap_pc    (exmem_q.pc),
    .trap_cause (exmem_q.exc_cause),
    .trap_tval  (exmem_q.exc_tval),
    .mret       (mem_mret),
    .mtvec_o    (csr_mtvec),
    .mepc_o     (csr_mepc)
  );

  logic [31:0] mem_result;
  always_comb begin
    unique case (exmem_q.ctrl.wb_sel)
      WB_PC4:  mem_result = exmem_q.pc + 32'd4;
      WB_MEM:  mem_result = mem_load_val;
      WB_CSR:  mem_result = csr_rdata;
      default: mem_result = exmem_q.alu_res;
    endcase
  end

  // ===========================================================================
  // Sequential update of PC and pipeline registers
  // Priority: dmem stall > trap/mret > EX redirect > load-use > fetch
  // ===========================================================================
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      pc_q    <= RESET_PC;
      ifid_q  <= '0;
      idex_q  <= '0;
      exmem_q <= '0;
      memwb_q <= '0;
    end else begin
      // ------------------------------------------------------------ PC
      if (stall_all)          pc_q <= pc_q;
      else if (mem_trap)      pc_q <= csr_mtvec;
      else if (mem_mret)      pc_q <= csr_mepc;
      else if (ex_redirect)   pc_q <= ex_npc;
      else if (ld_use)        pc_q <= pc_q;
      else if (imem_ready)    pc_q <= if_pred_npc;

      // ------------------------------------------------------------ IF/ID
      if (stall_all) begin
        ifid_q <= ifid_q;
      end else if (flush_trap || ex_redirect) begin
        ifid_q.valid <= 1'b0;
      end else if (!ld_use) begin
        ifid_q.valid    <= imem_ready;
        ifid_q.pc       <= pc_q;
        ifid_q.insn     <= imem_rdata;
        ifid_q.pred_npc <= if_pred_npc;
      end

      // ------------------------------------------------------------ ID/EX
      if (stall_all) begin
        // Re-capture forwarded operands: the producer may retire from WB
        // while we are frozen, after which it can no longer be forwarded.
        idex_q.rs1_val <= fwd_a;
        idex_q.rs2_val <= fwd_b;
      end else if (flush_trap || ex_redirect || ld_use) begin
        idex_q.valid <= 1'b0;
      end else begin
        idex_q.valid    <= ifid_q.valid;
        idex_q.pc       <= ifid_q.pc;
        idex_q.insn     <= ifid_q.insn;
        idex_q.pred_npc <= ifid_q.pred_npc;
        idex_q.ctrl     <= id_ctrl;
        idex_q.rs1      <= id_rs1;
        idex_q.rs2      <= id_rs2;
        idex_q.rd       <= id_rd;
        idex_q.rs1_val  <= id_rs1_val;
        idex_q.rs2_val  <= id_rs2_val;
      end

      // ------------------------------------------------------------ EX/MEM
      if (stall_all) begin
        exmem_q <= exmem_q;
      end else if (flush_trap) begin
        exmem_q.valid <= 1'b0;
      end else begin
        exmem_q.valid     <= idex_q.valid;
        exmem_q.pc        <= idex_q.pc;
        exmem_q.insn      <= idex_q.insn;
        exmem_q.ctrl      <= idex_q.ctrl;
        exmem_q.rd        <= idex_q.rd;
        exmem_q.alu_res   <= ex_alu_res;
        exmem_q.store_val <= fwd_b;
        exmem_q.csr_src   <= idex_q.ctrl.csr_imm ? idex_q.ctrl.imm : fwd_a;
        exmem_q.npc       <= ex_npc;
        exmem_q.exc       <= ex_exc;
        exmem_q.exc_cause <= ex_exc_cause;
        exmem_q.exc_tval  <= ex_exc_tval;
      end

      // ------------------------------------------------------------ MEM/WB
      if (stall_all) begin
        memwb_q.valid <= 1'b0;
      end else begin
        memwb_q.valid      <= exmem_q.valid;
        memwb_q.pc         <= exmem_q.pc;
        memwb_q.insn       <= exmem_q.insn;
        memwb_q.npc        <= mem_trap ? csr_mtvec : mem_mret ? csr_mepc : exmem_q.npc;
        memwb_q.rd_we      <= exmem_q.ctrl.rd_we && !exmem_q.exc;
        memwb_q.rd         <= exmem_q.rd;
        memwb_q.result     <= mem_result;
        memwb_q.trap       <= mem_trap;
        memwb_q.trap_cause <= exmem_q.exc_cause;
        memwb_q.mem_addr   <= mem_dreq ? dmem_addr : 32'd0;
        memwb_q.mem_rmask  <= (mem_dreq && exmem_q.ctrl.is_load)  ? mem_bmask : 4'd0;
        memwb_q.mem_wmask  <= (mem_dreq && exmem_q.ctrl.is_store) ? mem_bmask : 4'd0;
        memwb_q.mem_rdata  <= (mem_dreq && exmem_q.ctrl.is_load)  ? dmem_rdata : 32'd0;
        memwb_q.mem_wdata  <= (mem_dreq && exmem_q.ctrl.is_store) ?
                              (dmem_wdata & {{8{mem_bmask[3]}}, {8{mem_bmask[2]}},
                                             {8{mem_bmask[1]}}, {8{mem_bmask[0]}}}) : 32'd0;
      end
    end
  end

  // ===========================================================================
  // WB / retirement trace
  // ===========================================================================
  logic [63:0] order_q;
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n)              order_q <= '0;
    else if (memwb_q.valid)  order_q <= order_q + 64'd1;
  end

  assign rvfi_valid      = memwb_q.valid;
  assign rvfi_order      = order_q;
  assign rvfi_insn       = memwb_q.insn;
  assign rvfi_trap       = memwb_q.trap;
  assign rvfi_trap_cause = memwb_q.trap ? memwb_q.trap_cause : 32'd0;
  assign rvfi_pc_rdata   = memwb_q.pc;
  assign rvfi_pc_wdata   = memwb_q.npc;
  assign rvfi_rd_addr    = memwb_q.rd_we ? memwb_q.rd : 5'd0;
  assign rvfi_rd_wdata   = memwb_q.rd_we ? memwb_q.result : 32'd0;
  assign rvfi_mem_addr   = memwb_q.mem_addr;
  assign rvfi_mem_rmask  = memwb_q.mem_rmask;
  assign rvfi_mem_wmask  = memwb_q.mem_wmask;
  assign rvfi_mem_rdata  = memwb_q.mem_rdata;
  assign rvfi_mem_wdata  = memwb_q.mem_wdata;

endmodule : rv32i_core
