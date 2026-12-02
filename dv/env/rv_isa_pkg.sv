// -----------------------------------------------------------------------------
// rv_isa_pkg.sv - RV32I/Zicsr instruction encoder + platform constants for DV
// -----------------------------------------------------------------------------
package rv_isa_pkg;

  // ---------------------------------------------------------------- platform
  localparam int unsigned RAM_BASE   = 32'h0000_0000;
  localparam int unsigned RAM_BYTES  = 128 * 1024;
  localparam int unsigned BOOT_PC    = 32'h0000_0000;
  localparam int unsigned TRAP_VEC   = 32'h0000_0180;
  localparam int unsigned MAIN_PC    = 32'h0000_0200;
  localparam int unsigned DATA_BASE  = 32'h0001_0800;   // x30 points here
  localparam int unsigned TOHOST     = 32'h0001_FF00;

  // Register roles in generated programs
  localparam int unsigned REG_RA     = 1;    // call/return only
  localparam int unsigned REG_SCR0   = 28;   // trap handler: mcause
  localparam int unsigned REG_SCR1   = 29;   // trap handler: mepc
  localparam int unsigned REG_DBASE  = 30;   // data base pointer
  localparam int unsigned REG_LOOP   = 31;   // loop counter

  // ---------------------------------------------------------------- mnemonics
  typedef enum int {
    LUI, AUIPC, JAL, JALR,
    BEQ, BNE, BLT, BGE, BLTU, BGEU,
    LB, LH, LW, LBU, LHU,
    SB, SH, SW,
    ADDI, SLTI, SLTIU, XORI, ORI, ANDI, SLLI, SRLI, SRAI,
    ADD, SUB, SLL, SLT, SLTU, XOR_, SRL, SRA, OR_, AND_,
    FENCE, ECALL, EBREAK, MRET,
    CSRRW, CSRRS, CSRRC, CSRRWI, CSRRSI, CSRRCI,
    ILLEGAL
  } rv_mn_e;

  typedef enum int {
    CLS_ALU, CLS_ALU_IMM, CLS_LUI, CLS_LOAD, CLS_STORE, CLS_BRANCH,
    CLS_JUMP, CLS_CSR, CLS_SYSTEM, CLS_FENCE, CLS_ILLEGAL
  } rv_cls_e;

  // CSR addresses
  localparam bit [11:0] CSR_MSTATUS = 12'h300, CSR_MISA  = 12'h301, CSR_MTVEC = 12'h305,
                        CSR_MSCRATCH = 12'h340, CSR_MEPC = 12'h341, CSR_MCAUSE = 12'h342,
                        CSR_MTVAL = 12'h343, CSR_MVENDORID = 12'hF11, CSR_MARCHID = 12'hF12,
                        CSR_MIMPID = 12'hF13, CSR_MHARTID = 12'hF14;

  // ------------------------------------------------------------------ helpers
  function automatic bit [31:0] enc_r(bit [6:0] f7, bit [4:0] rs2, bit [4:0] rs1,
                                      bit [2:0] f3, bit [4:0] rd, bit [6:0] op);
    return {f7, rs2, rs1, f3, rd, op};
  endfunction

  function automatic bit [31:0] enc_i(int imm, bit [4:0] rs1, bit [2:0] f3, bit [4:0] rd,
                                      bit [6:0] op);
    bit [31:0] u = imm;
    return {u[11:0], rs1, f3, rd, op};
  endfunction

  function automatic bit [31:0] enc_s(int imm, bit [4:0] rs2, bit [4:0] rs1, bit [2:0] f3);
    bit [31:0] u = imm;
    return {u[11:5], rs2, rs1, f3, u[4:0], 7'b0100011};
  endfunction

  function automatic bit [31:0] enc_b(int imm, bit [4:0] rs2, bit [4:0] rs1, bit [2:0] f3);
    bit [31:0] u = imm;
    return {u[12], u[10:5], rs2, rs1, f3, u[4:1], u[11], 7'b1100011};
  endfunction

  function automatic bit [31:0] enc_u(int imm20, bit [4:0] rd, bit [6:0] op);
    bit [31:0] u = imm20;
    return {u[19:0], rd, op};
  endfunction

  function automatic bit [31:0] enc_j(int imm, bit [4:0] rd);
    bit [31:0] u = imm;
    return {u[20], u[10:1], u[11], u[19:12], rd, 7'b1101111};
  endfunction

  // Encode one instruction. `imm` is the byte offset / immediate / shamt /
  // zimm as appropriate; for ILLEGAL it is the raw instruction word.
  function automatic bit [31:0] encode(rv_mn_e mn, bit [4:0] rd, bit [4:0] rs1,
                                       bit [4:0] rs2, int imm, bit [11:0] csr = 0);
    case (mn)
      LUI:    return enc_u(imm, rd, 7'b0110111);
      AUIPC:  return enc_u(imm, rd, 7'b0010111);
      JAL:    return enc_j(imm, rd);
      JALR:   return enc_i(imm, rs1, 3'b000, rd, 7'b1100111);
      BEQ:    return enc_b(imm, rs2, rs1, 3'b000);
      BNE:    return enc_b(imm, rs2, rs1, 3'b001);
      BLT:    return enc_b(imm, rs2, rs1, 3'b100);
      BGE:    return enc_b(imm, rs2, rs1, 3'b101);
      BLTU:   return enc_b(imm, rs2, rs1, 3'b110);
      BGEU:   return enc_b(imm, rs2, rs1, 3'b111);
      LB:     return enc_i(imm, rs1, 3'b000, rd, 7'b0000011);
      LH:     return enc_i(imm, rs1, 3'b001, rd, 7'b0000011);
      LW:     return enc_i(imm, rs1, 3'b010, rd, 7'b0000011);
      LBU:    return enc_i(imm, rs1, 3'b100, rd, 7'b0000011);
      LHU:    return enc_i(imm, rs1, 3'b101, rd, 7'b0000011);
      SB:     return enc_s(imm, rs2, rs1, 3'b000);
      SH:     return enc_s(imm, rs2, rs1, 3'b001);
      SW:     return enc_s(imm, rs2, rs1, 3'b010);
      ADDI:   return enc_i(imm, rs1, 3'b000, rd, 7'b0010011);
      SLTI:   return enc_i(imm, rs1, 3'b010, rd, 7'b0010011);
      SLTIU:  return enc_i(imm, rs1, 3'b011, rd, 7'b0010011);
      XORI:   return enc_i(imm, rs1, 3'b100, rd, 7'b0010011);
      ORI:    return enc_i(imm, rs1, 3'b110, rd, 7'b0010011);
      ANDI:   return enc_i(imm, rs1, 3'b111, rd, 7'b0010011);
      SLLI:   return enc_r(7'h00, 5'(imm), rs1, 3'b001, rd, 7'b0010011);
      SRLI:   return enc_r(7'h00, 5'(imm), rs1, 3'b101, rd, 7'b0010011);
      SRAI:   return enc_r(7'h20, 5'(imm), rs1, 3'b101, rd, 7'b0010011);
      ADD:    return enc_r(7'h00, rs2, rs1, 3'b000, rd, 7'b0110011);
      SUB:    return enc_r(7'h20, rs2, rs1, 3'b000, rd, 7'b0110011);
      SLL:    return enc_r(7'h00, rs2, rs1, 3'b001, rd, 7'b0110011);
      SLT:    return enc_r(7'h00, rs2, rs1, 3'b010, rd, 7'b0110011);
      SLTU:   return enc_r(7'h00, rs2, rs1, 3'b011, rd, 7'b0110011);
      XOR_:   return enc_r(7'h00, rs2, rs1, 3'b100, rd, 7'b0110011);
      SRL:    return enc_r(7'h00, rs2, rs1, 3'b101, rd, 7'b0110011);
      SRA:    return enc_r(7'h20, rs2, rs1, 3'b101, rd, 7'b0110011);
      OR_:    return enc_r(7'h00, rs2, rs1, 3'b110, rd, 7'b0110011);
      AND_:   return enc_r(7'h00, rs2, rs1, 3'b111, rd, 7'b0110011);
      FENCE:  return 32'h0ff0_000f;
      ECALL:  return 32'h0000_0073;
      EBREAK: return 32'h0010_0073;
      MRET:   return 32'h3020_0073;
      CSRRW:  return {csr, rs1, 3'b001, rd, 7'b1110011};
      CSRRS:  return {csr, rs1, 3'b010, rd, 7'b1110011};
      CSRRC:  return {csr, rs1, 3'b011, rd, 7'b1110011};
      // Immediate CSR forms: the rs1 field carries the 5-bit zimm
      CSRRWI: return {csr, rs1, 3'b101, rd, 7'b1110011};
      CSRRSI: return {csr, rs1, 3'b110, rd, 7'b1110011};
      CSRRCI: return {csr, rs1, 3'b111, rd, 7'b1110011};
      default: return imm;   // ILLEGAL: raw word
    endcase
  endfunction

  // Classify a raw instruction word (used by coverage on the retire stream)
  function automatic rv_cls_e classify(bit [31:0] insn);
    case (insn[6:0])
      7'b0110011: return CLS_ALU;
      7'b0010011: return CLS_ALU_IMM;
      7'b0110111,
      7'b0010111: return CLS_LUI;
      7'b0000011: return CLS_LOAD;
      7'b0100011: return CLS_STORE;
      7'b1100011: return CLS_BRANCH;
      7'b1101111,
      7'b1100111: return CLS_JUMP;
      7'b0001111: return CLS_FENCE;
      7'b1110011: return (insn[14:12] == 3'b000) ? CLS_SYSTEM : CLS_CSR;
      default:    return CLS_ILLEGAL;
    endcase
  endfunction

  // Decode a raw word back to a mnemonic (ILLEGAL for anything not RV32I/Zicsr)
  function automatic rv_mn_e decode_mn(bit [31:0] w);
    bit [2:0] f3 = w[14:12];
    bit [6:0] f7 = w[31:25];
    if (w[1:0] != 2'b11) return ILLEGAL;
    case (w[6:0])
      7'b0110111: return LUI;
      7'b0010111: return AUIPC;
      7'b1101111: return JAL;
      7'b1100111: return (f3 == 0) ? JALR : ILLEGAL;
      7'b1100011: case (f3) 0: return BEQ; 1: return BNE; 4: return BLT; 5: return BGE;
                            6: return BLTU; 7: return BGEU; default: return ILLEGAL; endcase
      7'b0000011: case (f3) 0: return LB; 1: return LH; 2: return LW; 4: return LBU;
                            5: return LHU; default: return ILLEGAL; endcase
      7'b0100011: case (f3) 0: return SB; 1: return SH; 2: return SW; default: return ILLEGAL; endcase
      7'b0010011: case (f3)
                    0: return ADDI; 2: return SLTI; 3: return SLTIU; 4: return XORI;
                    6: return ORI;  7: return ANDI;
                    1: return (f7 == 0) ? SLLI : ILLEGAL;
                    default: return (f7 == 0) ? SRLI : (f7 == 7'h20) ? SRAI : ILLEGAL;
                  endcase
      7'b0110011: begin
                    if (f7 == 7'h20) return (f3 == 0) ? SUB : (f3 == 5) ? SRA : ILLEGAL;
                    if (f7 != 0) return ILLEGAL;
                    case (f3) 0: return ADD; 1: return SLL; 2: return SLT; 3: return SLTU;
                              4: return XOR_; 5: return SRL; 6: return OR_; default: return AND_; endcase
                  end
      7'b0001111: return (f3 == 0) ? FENCE : ILLEGAL;
      7'b1110011: begin
                    if (w == 32'h0000_0073) return ECALL;
                    if (w == 32'h0010_0073) return EBREAK;
                    if (w == 32'h3020_0073) return MRET;
                    case (f3) 1: return CSRRW; 2: return CSRRS; 3: return CSRRC;
                              5: return CSRRWI; 6: return CSRRSI; 7: return CSRRCI;
                              default: return ILLEGAL; endcase
                  end
      default:    return ILLEGAL;
    endcase
  endfunction

  // Pool of guaranteed-illegal encodings (each exercises a different
  // decoder legality check)
  function automatic bit [31:0] illegal_word(int unsigned sel);
    case (sel % 10)
      0: return 32'h0000_0000;                                   // all-zero
      1: return 32'hffff_ffff;                                   // all-ones
      2: return enc_r(7'h01, 5'd2, 5'd1, 3'b000, 5'd3, 7'b0110011);  // MUL (no M ext)
      3: return enc_r(7'h20, 5'd2, 5'd1, 3'b001, 5'd3, 7'b0110011);  // SLL f7=0x20
      4: return enc_i(0, 5'd1, 3'b011, 5'd3, 7'b0000011);            // LD on RV32
      5: return enc_i(0, 5'd0, 3'b001, 5'd0, 7'b0001111);            // FENCE.I
      6: return 32'h1050_0073;                                       // WFI
      7: return {12'hC00, 5'd0, 3'b010, 5'd5, 7'b1110011};           // csrr cycle (absent)
      8: return {CSR_MHARTID, 5'd1, 3'b001, 5'd0, 7'b1110011};      // write RO CSR
      default: return enc_b(0, 5'd1, 5'd2, 3'b010);                 // branch f3=010
    endcase
  endfunction

endpackage : rv_isa_pkg
