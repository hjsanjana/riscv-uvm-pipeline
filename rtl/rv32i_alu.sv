// -----------------------------------------------------------------------------
// rv32i_alu.sv - RV32I integer ALU and branch comparator
// -----------------------------------------------------------------------------
module rv32i_alu
  import rv32i_pkg::*;
(
  input  alu_op_e     op,
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic [31:0] y
);
  always_comb begin
    unique case (op)
      ALU_ADD:  y = a + b;
      ALU_SUB:  y = a - b;
      ALU_SLL:  y = a << b[4:0];
      ALU_SLT:  y = {31'b0, $signed(a) < $signed(b)};
      ALU_SLTU: y = {31'b0, a < b};
      ALU_XOR:  y = a ^ b;
      ALU_SRL:  y = a >> b[4:0];
      ALU_SRA:  y = $unsigned($signed(a) >>> b[4:0]);
      ALU_OR:   y = a | b;
      ALU_AND:  y = a & b;
      default:  y = '0;
    endcase
  end
endmodule : rv32i_alu


module rv32i_branch_cmp (
  input  logic [2:0]  funct3,
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic        taken
);
  always_comb begin
    unique case (funct3)
      3'b000:  taken = (a == b);                       // BEQ
      3'b001:  taken = (a != b);                       // BNE
      3'b100:  taken = ($signed(a) <  $signed(b));     // BLT
      3'b101:  taken = ($signed(a) >= $signed(b));     // BGE
      3'b110:  taken = (a <  b);                       // BLTU
      3'b111:  taken = (a >= b);                       // BGEU
      default: taken = 1'b0;
    endcase
  end
endmodule : rv32i_branch_cmp
