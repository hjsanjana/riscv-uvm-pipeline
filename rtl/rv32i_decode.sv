// -----------------------------------------------------------------------------
// rv32i_decode.sv - full RV32I + Zicsr + MRET decoder with strict legality
//
// Every encoding that is not a legal RV32I/Zicsr/MRET instruction raises an
// illegal-instruction exception (mtval = instruction bits). Reserved funct3 /
// funct7 combinations, writes to read-only CSRs and unknown CSRs are illegal.
// -----------------------------------------------------------------------------
module rv32i_decode
  import rv32i_pkg::*;
(
  input  logic [31:0] insn,
  output ctrl_t       ctrl
);

  logic [6:0] opcode;
  logic [2:0] funct3;
  logic [6:0] funct7;
  logic [4:0] rs1, rd;
  logic [11:0] csr;

  assign opcode = insn[6:0];
  assign funct3 = insn[14:12];
  assign funct7 = insn[31:25];
  assign rs1    = insn[19:15];
  assign rd     = insn[11:7];
  assign csr    = insn[31:20];

  // Immediates
  logic [31:0] imm_i, imm_s, imm_b, imm_u, imm_j, imm_z;
  assign imm_i = {{20{insn[31]}}, insn[31:20]};
  assign imm_s = {{20{insn[31]}}, insn[31:25], insn[11:7]};
  assign imm_b = {{19{insn[31]}}, insn[31], insn[7], insn[30:25], insn[11:8], 1'b0};
  assign imm_u = {insn[31:12], 12'b0};
  assign imm_j = {{11{insn[31]}}, insn[31], insn[19:12], insn[20], insn[30:21], 1'b0};
  assign imm_z = {27'b0, rs1};

  logic illegal;

  always_comb begin
    ctrl            = '0;
    ctrl.alu_op     = ALU_ADD;
    ctrl.wb_sel     = WB_ALU;
    ctrl.csr_op     = CSR_NONE;
    ctrl.funct3     = funct3;
    ctrl.exc_cause  = EXC_ILLEGAL_INSN;
    illegal         = 1'b0;

    if (insn[1:0] != 2'b11) begin
      illegal = 1'b1;                    // compressed / all-zero encodings
    end else begin
      unique case (opcode)
        OP_LUI: begin
          ctrl.a_is_zero = 1'b1; ctrl.b_is_imm = 1'b1; ctrl.imm = imm_u; ctrl.rd_we = 1'b1;
        end
        OP_AUIPC: begin
          ctrl.a_is_pc = 1'b1; ctrl.b_is_imm = 1'b1; ctrl.imm = imm_u; ctrl.rd_we = 1'b1;
        end
        OP_JAL: begin
          ctrl.is_jal = 1'b1; ctrl.imm = imm_j; ctrl.rd_we = 1'b1; ctrl.wb_sel = WB_PC4;
        end
        OP_JALR: begin
          ctrl.is_jalr = 1'b1; ctrl.imm = imm_i; ctrl.rd_we = 1'b1; ctrl.wb_sel = WB_PC4;
          ctrl.uses_rs1 = 1'b1;
          illegal = (funct3 != 3'b000);
        end
        OP_BRANCH: begin
          ctrl.is_branch = 1'b1; ctrl.imm = imm_b; ctrl.uses_rs1 = 1'b1; ctrl.uses_rs2 = 1'b1;
          illegal = (funct3 == 3'b010) || (funct3 == 3'b011);
        end
        OP_LOAD: begin
          ctrl.is_load = 1'b1; ctrl.b_is_imm = 1'b1; ctrl.imm = imm_i; ctrl.rd_we = 1'b1;
          ctrl.wb_sel = WB_MEM; ctrl.uses_rs1 = 1'b1;
          illegal = (funct3 == 3'b011) || (funct3 == 3'b110) || (funct3 == 3'b111);
        end
        OP_STORE: begin
          ctrl.is_store = 1'b1; ctrl.b_is_imm = 1'b1; ctrl.imm = imm_s;
          ctrl.uses_rs1 = 1'b1; ctrl.uses_rs2 = 1'b1;
          illegal = (funct3 > 3'b010);
        end
        OP_IMM: begin
          ctrl.b_is_imm = 1'b1; ctrl.imm = imm_i; ctrl.rd_we = 1'b1; ctrl.uses_rs1 = 1'b1;
          unique case (funct3)
            3'b000: ctrl.alu_op = ALU_ADD;
            3'b010: ctrl.alu_op = ALU_SLT;
            3'b011: ctrl.alu_op = ALU_SLTU;
            3'b100: ctrl.alu_op = ALU_XOR;
            3'b110: ctrl.alu_op = ALU_OR;
            3'b111: ctrl.alu_op = ALU_AND;
            3'b001: begin
              ctrl.alu_op = ALU_SLL;
              illegal = (funct7 != 7'b0000000);
            end
            3'b101: begin
              ctrl.alu_op = funct7[5] ? ALU_SRA : ALU_SRL;
              illegal = (funct7 != 7'b0000000) && (funct7 != 7'b0100000);
            end
            default: ;
          endcase
        end
        OP_REG: begin
          ctrl.rd_we = 1'b1; ctrl.uses_rs1 = 1'b1; ctrl.uses_rs2 = 1'b1;
          unique case (funct3)
            3'b000: ctrl.alu_op = funct7[5] ? ALU_SUB : ALU_ADD;
            3'b001: ctrl.alu_op = ALU_SLL;
            3'b010: ctrl.alu_op = ALU_SLT;
            3'b011: ctrl.alu_op = ALU_SLTU;
            3'b100: ctrl.alu_op = ALU_XOR;
            3'b101: ctrl.alu_op = funct7[5] ? ALU_SRA : ALU_SRL;
            3'b110: ctrl.alu_op = ALU_OR;
            3'b111: ctrl.alu_op = ALU_AND;
            default: ;
          endcase
          if (funct3 == 3'b000 || funct3 == 3'b101)
            illegal = (funct7 != 7'b0000000) && (funct7 != 7'b0100000);
          else
            illegal = (funct7 != 7'b0000000);
        end
        OP_FENCE: begin
          // FENCE is a NOP on this in-order, single-hart core. FENCE.I
          // (Zifencei) is not implemented and therefore illegal.
          illegal = (funct3 != 3'b000);
        end
        OP_SYSTEM: begin
          if (funct3 == 3'b000) begin
            if (insn == 32'h0000_0073) begin
              ctrl.exc = 1'b1; ctrl.exc_cause = EXC_ECALL_M;
            end else if (insn == 32'h0010_0073) begin
              ctrl.exc = 1'b1; ctrl.exc_cause = EXC_BREAKPOINT;
            end else if (insn == 32'h3020_0073) begin
              ctrl.is_mret = 1'b1;
            end else begin
              illegal = 1'b1;                       // WFI, SRET, ... not implemented
            end
          end else if (funct3 == 3'b100) begin
            illegal = 1'b1;
          end else begin
            ctrl.csr_imm = funct3[2];
            ctrl.imm     = imm_z;
            ctrl.rd_we   = 1'b1;
            ctrl.wb_sel  = WB_CSR;
            ctrl.uses_rs1 = ~funct3[2];
            unique case (funct3[1:0])
              2'b01:   ctrl.csr_op = CSR_RW;
              2'b10:   ctrl.csr_op = CSR_RS;
              default: ctrl.csr_op = CSR_RC;
            endcase
            // CSRRW always writes; CSRRS/C write only when rs1/zimm != 0.
            ctrl.csr_wr = (ctrl.csr_op == CSR_RW) || (rs1 != 5'd0);
            illegal = !csr_exists(csr) || (ctrl.csr_wr && (csr[11:10] == 2'b11));
          end
        end
        default: illegal = 1'b1;
      endcase
    end

    if (illegal) begin
      ctrl.exc       = 1'b1;
      ctrl.exc_cause = EXC_ILLEGAL_INSN;
    end
    if (ctrl.exc) begin
      // An excepting instruction must have no architectural side effects.
      ctrl.rd_we    = 1'b0;
      ctrl.is_load  = 1'b0;
      ctrl.is_store = 1'b0;
      ctrl.is_branch = 1'b0;
      ctrl.is_jal   = 1'b0;
      ctrl.is_jalr  = 1'b0;
      ctrl.is_mret  = 1'b0;
      ctrl.csr_op   = CSR_NONE;
      ctrl.csr_wr   = 1'b0;
    end
    if (rd == 5'd0) ctrl.rd_we = 1'b0;
  end

endmodule : rv32i_decode
