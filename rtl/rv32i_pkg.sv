// -----------------------------------------------------------------------------
// rv32i_pkg.sv - shared types/constants for the RV32I 5-stage pipelined core
// -----------------------------------------------------------------------------
package rv32i_pkg;

  // ---------------------------------------------------------------------------
  // Major opcodes (inst[6:0])
  // ---------------------------------------------------------------------------
  localparam logic [6:0] OP_LUI    = 7'b0110111;
  localparam logic [6:0] OP_AUIPC  = 7'b0010111;
  localparam logic [6:0] OP_JAL    = 7'b1101111;
  localparam logic [6:0] OP_JALR   = 7'b1100111;
  localparam logic [6:0] OP_BRANCH = 7'b1100011;
  localparam logic [6:0] OP_LOAD   = 7'b0000011;
  localparam logic [6:0] OP_STORE  = 7'b0100011;
  localparam logic [6:0] OP_IMM    = 7'b0010011;
  localparam logic [6:0] OP_REG    = 7'b0110011;
  localparam logic [6:0] OP_FENCE  = 7'b0001111;
  localparam logic [6:0] OP_SYSTEM = 7'b1110011;

  // ---------------------------------------------------------------------------
  // Machine-mode exception causes (mcause values, interrupt bit = 0)
  // ---------------------------------------------------------------------------
  localparam logic [31:0] EXC_INSN_MISALIGNED  = 32'd0;
  localparam logic [31:0] EXC_ILLEGAL_INSN     = 32'd2;
  localparam logic [31:0] EXC_BREAKPOINT       = 32'd3;
  localparam logic [31:0] EXC_LOAD_MISALIGNED  = 32'd4;
  localparam logic [31:0] EXC_STORE_MISALIGNED = 32'd6;
  localparam logic [31:0] EXC_ECALL_M          = 32'd11;

  // ---------------------------------------------------------------------------
  // Implemented CSRs (Zicsr, M-mode only)
  // ---------------------------------------------------------------------------
  localparam logic [11:0] CSR_MSTATUS   = 12'h300;
  localparam logic [11:0] CSR_MISA      = 12'h301;
  localparam logic [11:0] CSR_MTVEC     = 12'h305;
  localparam logic [11:0] CSR_MSCRATCH  = 12'h340;
  localparam logic [11:0] CSR_MEPC      = 12'h341;
  localparam logic [11:0] CSR_MCAUSE    = 12'h342;
  localparam logic [11:0] CSR_MTVAL     = 12'h343;
  localparam logic [11:0] CSR_MVENDORID = 12'hF11;
  localparam logic [11:0] CSR_MARCHID   = 12'hF12;
  localparam logic [11:0] CSR_MIMPID    = 12'hF13;
  localparam logic [11:0] CSR_MHARTID   = 12'hF14;

  localparam logic [31:0] MISA_VALUE    = 32'h4000_0100;  // MXL=1 (RV32), 'I'

  // ---------------------------------------------------------------------------
  // Decoded control
  // ---------------------------------------------------------------------------
  typedef enum logic [3:0] {
    ALU_ADD, ALU_SUB, ALU_SLL, ALU_SLT, ALU_SLTU,
    ALU_XOR, ALU_SRL, ALU_SRA, ALU_OR,  ALU_AND
  } alu_op_e;

  typedef enum logic [1:0] {
    WB_ALU = 2'd0,   // ALU result
    WB_PC4 = 2'd1,   // link address (JAL/JALR)
    WB_MEM = 2'd2,   // load data       (available end of MEM -> load-use interlock)
    WB_CSR = 2'd3    // CSR read data   (available end of MEM -> same interlock)
  } wb_sel_e;

  typedef enum logic [1:0] {
    CSR_NONE = 2'd0, CSR_RW = 2'd1, CSR_RS = 2'd2, CSR_RC = 2'd3
  } csr_op_e;

  typedef struct packed {
    alu_op_e     alu_op;
    logic        a_is_pc;     // operand A = PC     (AUIPC, JAL)
    logic        a_is_zero;   // operand A = 0      (LUI)
    logic        b_is_imm;    // operand B = imm
    logic        rd_we;
    wb_sel_e     wb_sel;
    logic        is_load;
    logic        is_store;
    logic        is_branch;
    logic        is_jal;
    logic        is_jalr;
    logic [2:0]  funct3;
    csr_op_e     csr_op;
    logic        csr_imm;     // CSRR*I : source is zimm
    logic        csr_wr;      // instruction actually writes the CSR
    logic        is_mret;
    logic        uses_rs1;
    logic        uses_rs2;
    logic        exc;         // decode-time exception (illegal / ecall / ebreak)
    logic [31:0] exc_cause;
    logic [31:0] imm;
  } ctrl_t;

  // ---------------------------------------------------------------------------
  // CSR legality: returns 1 if the CSR exists. Read-only CSRs are
  // encoded by csr[11:10] == 2'b11 per the privileged spec.
  // ---------------------------------------------------------------------------
  function automatic logic csr_exists(input logic [11:0] csr);
    case (csr)
      CSR_MSTATUS, CSR_MISA, CSR_MTVEC, CSR_MSCRATCH, CSR_MEPC,
      CSR_MCAUSE, CSR_MTVAL, CSR_MVENDORID, CSR_MARCHID,
      CSR_MIMPID, CSR_MHARTID: csr_exists = 1'b1;
      default:                 csr_exists = 1'b0;
    endcase
  endfunction

endpackage : rv32i_pkg
