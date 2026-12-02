// -----------------------------------------------------------------------------
// rv32i_regfile.sv - 31 x 32-bit register file (x0 hard-wired to zero)
//   2 asynchronous read ports (ID), 1 synchronous write port (WB).
//   Write-before-read bypass so an instruction in ID sees the value being
//   written by WB in the same cycle (removes the classic 3rd forwarding path).
// -----------------------------------------------------------------------------
module rv32i_regfile (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [4:0]  raddr1,
  input  logic [4:0]  raddr2,
  output logic [31:0] rdata1,
  output logic [31:0] rdata2,
  input  logic        we,
  input  logic [4:0]  waddr,
  input  logic [31:0] wdata
);
  logic [31:0] regs [1:31];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 1; i < 32; i++) regs[i] <= '0;
    end else if (we && waddr != 5'd0) begin
      regs[waddr] <= wdata;
    end
  end

  always_comb begin
    if (raddr1 == 5'd0)                rdata1 = '0;
    else if (we && waddr == raddr1)    rdata1 = wdata;
    else                               rdata1 = regs[raddr1];

    if (raddr2 == 5'd0)                rdata2 = '0;
    else if (we && waddr == raddr2)    rdata2 = wdata;
    else                               rdata2 = regs[raddr2];
  end
endmodule : rv32i_regfile
