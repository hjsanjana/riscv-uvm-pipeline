// -----------------------------------------------------------------------------
// rv_ifs.sv - testbench interfaces
//   rv_mem_if   : instruction + data memory with a backdoor-loadable RAM model.
//                 Read data is combinational; *_ready is driven by the UVM
//                 memory driver to inject wait states.
//   rv_rvfi_if  : retirement trace from the core's WB stage
//   rv_probe_if : white-box pipeline events used for coverage and perf stats
// -----------------------------------------------------------------------------
interface rv_mem_if (input logic clk);
  import rv_isa_pkg::*;

  localparam int unsigned WORDS = RAM_BYTES / 4;

  logic        rst_n;

  logic        imem_req;
  logic [31:0] imem_addr;
  logic [31:0] imem_rdata;
  logic        imem_ready;

  logic        dmem_req;
  logic        dmem_we;
  logic [31:0] dmem_addr;
  logic [31:0] dmem_wdata;
  logic [3:0]  dmem_wstrb;
  logic [31:0] dmem_rdata;
  logic        dmem_ready;

  logic [31:0] ram [WORDS];
  int unsigned oob_accesses;

  function automatic bit in_ram(logic [31:0] a);
    return (a >= RAM_BASE) && (a < RAM_BASE + RAM_BYTES);
  endfunction

  assign imem_rdata = in_ram(imem_addr) ? ram[(imem_addr - RAM_BASE) >> 2] : 32'h0;
  assign dmem_rdata = in_ram(dmem_addr) ? ram[(dmem_addr - RAM_BASE) >> 2] : 32'h0;

  always @(posedge clk) begin
    if (rst_n && dmem_req && dmem_ready) begin
      if (!in_ram(dmem_addr)) begin
        oob_accesses <= oob_accesses + 1;
      end else if (dmem_we) begin
        for (int b = 0; b < 4; b++)
          if (dmem_wstrb[b]) ram[(dmem_addr - RAM_BASE) >> 2][8*b +: 8] <= dmem_wdata[8*b +: 8];
      end
    end
  end

  // Backdoor access for program loading and end-of-test memory comparison
  function automatic void bd_write(int unsigned addr, int unsigned data);
    if (in_ram(addr)) ram[(addr - RAM_BASE) >> 2] = data;
  endfunction

  function automatic int unsigned bd_read(int unsigned addr);
    return in_ram(addr) ? ram[(addr - RAM_BASE) >> 2] : 0;
  endfunction

  function automatic void bd_clear();
    for (int i = 0; i < WORDS; i++) ram[i] = '0;
  endfunction

  // Monitor samples just before the edge; driver updates just after it.
  clocking mon_cb @(posedge clk);
    default input #1step;
    input rst_n, imem_req, imem_addr, imem_ready,
          dmem_req, dmem_we, dmem_addr, dmem_wdata, dmem_wstrb, dmem_rdata, dmem_ready;
  endclocking

  clocking drv_cb @(posedge clk);
    default output #1;
    output imem_ready, dmem_ready;
  endclocking
endinterface : rv_mem_if


interface rv_rvfi_if (input logic clk);
  logic        rst_n;
  logic        valid;
  logic [63:0] order;
  logic [31:0] insn;
  logic        trap;
  logic [31:0] trap_cause;
  logic [31:0] pc_rdata;
  logic [31:0] pc_wdata;
  logic [4:0]  rd_addr;
  logic [31:0] rd_wdata;
  logic [31:0] mem_addr;
  logic [3:0]  mem_rmask;
  logic [3:0]  mem_wmask;
  logic [31:0] mem_rdata;
  logic [31:0] mem_wdata;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rst_n, valid, order, insn, trap, trap_cause, pc_rdata, pc_wdata, rd_addr, rd_wdata,
          mem_addr, mem_rmask, mem_wmask, mem_rdata, mem_wdata;
  endclocking
endinterface : rv_rvfi_if


interface rv_probe_if (input logic clk);
  logic        rst_n;
  logic        stall_all;      // dmem wait state freezes the pipe
  logic        ld_use;         // load/CSR-use interlock bubble
  logic        ex_redirect;    // branch/jump misprediction resolved in EX
  logic        flush_trap;     // trap or MRET committing in MEM
  logic        if_bubble;      // imem not ready
  logic        ex_valid;
  logic        ex_is_branch;
  logic        ex_is_jump;
  logic        ex_take;        // control transfer actually taken
  logic        ex_pred_taken;  // fetch predicted a redirect for this insn
  logic [1:0]  fwd_a_sel;      // 0 = RF, 1 = MEM, 2 = WB
  logic [1:0]  fwd_b_sel;
  logic        ex_uses_rs1;
  logic        ex_uses_rs2;

  clocking mon_cb @(posedge clk);
    default input #1step;
    input rst_n, stall_all, ld_use, ex_redirect, flush_trap, if_bubble, ex_valid,
          ex_is_branch, ex_is_jump, ex_take, ex_pred_taken, fwd_a_sel, fwd_b_sel,
          ex_uses_rs1, ex_uses_rs2;
  endclocking
endinterface : rv_probe_if
