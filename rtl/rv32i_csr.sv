// -----------------------------------------------------------------------------
// rv32i_csr.sv - Machine-mode CSR file + trap/MRET state update
//
// Lives in the MEM stage, which is the single commit point of the pipeline:
// CSR reads/writes, trap entry and MRET all happen here, in program order,
// so no CSR hazard logic is needed.
//
// WARL behaviour (mirrored exactly by the C++ golden model):
//   mstatus : only MIE[3] / MPIE[7] writable, MPP[12:11] reads as 2'b11 (M)
//   mtvec   : direct mode only, bits[1:0] read as 0
//   mepc    : bits[1:0] read as 0 (IALIGN = 32)
//   misa    : read-only value, writes ignored
// -----------------------------------------------------------------------------
module rv32i_csr
  import rv32i_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  // CSR instruction access
  input  logic        csr_en,       // valid CSR instruction committing in MEM
  input  csr_op_e     csr_op,
  input  logic        csr_wr,
  input  logic [11:0] csr_addr,
  input  logic [31:0] csr_src,      // rs1 value or zimm
  output logic [31:0] csr_rdata,
  // Trap / return
  input  logic        trap,
  input  logic [31:0] trap_pc,
  input  logic [31:0] trap_cause,
  input  logic [31:0] trap_tval,
  input  logic        mret,
  output logic [31:0] mtvec_o,
  output logic [31:0] mepc_o
);
  logic        mie_q, mpie_q;
  logic [31:0] mtvec_q, mscratch_q, mepc_q, mcause_q, mtval_q;

  logic unused_trap_pc_lsbs;
  assign unused_trap_pc_lsbs = ^trap_pc[1:0];   // mepc is IALIGN=32

  logic [31:0] mstatus_rd;
  assign mstatus_rd = {19'b0, 2'b11, 3'b0, mpie_q, 3'b0, mie_q, 3'b0};

  always_comb begin
    unique case (csr_addr)
      CSR_MSTATUS:   csr_rdata = mstatus_rd;
      CSR_MISA:      csr_rdata = MISA_VALUE;
      CSR_MTVEC:     csr_rdata = mtvec_q;
      CSR_MSCRATCH:  csr_rdata = mscratch_q;
      CSR_MEPC:      csr_rdata = mepc_q;
      CSR_MCAUSE:    csr_rdata = mcause_q;
      CSR_MTVAL:     csr_rdata = mtval_q;
      default:       csr_rdata = '0;   // mvendorid/marchid/mimpid/mhartid = 0
    endcase
  end

  logic [31:0] wval;
  always_comb begin
    unique case (csr_op)
      CSR_RW:  wval = csr_src;
      CSR_RS:  wval = csr_rdata | csr_src;
      CSR_RC:  wval = csr_rdata & ~csr_src;
      default: wval = csr_rdata;
    endcase
  end

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mie_q      <= 1'b0;
      mpie_q     <= 1'b0;
      mtvec_q    <= '0;
      mscratch_q <= '0;
      mepc_q     <= '0;
      mcause_q   <= '0;
      mtval_q    <= '0;
    end else if (trap) begin
      mepc_q   <= {trap_pc[31:2], 2'b00};
      mcause_q <= trap_cause;
      mtval_q  <= trap_tval;
      mpie_q   <= mie_q;
      mie_q    <= 1'b0;
    end else if (mret) begin
      mie_q    <= mpie_q;
      mpie_q   <= 1'b1;
    end else if (csr_en && csr_wr) begin
      unique case (csr_addr)
        CSR_MSTATUS:  begin mie_q <= wval[3]; mpie_q <= wval[7]; end
        CSR_MTVEC:    mtvec_q    <= {wval[31:2], 2'b00};
        CSR_MSCRATCH: mscratch_q <= wval;
        CSR_MEPC:     mepc_q     <= {wval[31:2], 2'b00};
        CSR_MCAUSE:   mcause_q   <= wval;
        CSR_MTVAL:    mtval_q    <= wval;
        default: ;                       // misa: WARL, writes ignored
      endcase
    end
  end

  assign mtvec_o = mtvec_q;
  assign mepc_o  = mepc_q;
endmodule : rv32i_csr
