// -----------------------------------------------------------------------------
// rv32i_core_sva.sv - protocol and microarchitectural invariants of rv32i_core
//
// These are checked on every cycle of every test, independently of the
// lock-step scoreboard, so they catch some bugs earlier (closer to the cause)
// and catch timing bugs that are architecturally invisible.
// -----------------------------------------------------------------------------
`include "uvm_macros.svh"

module rv32i_core_sva
  import uvm_pkg::*;
#(
  parameter int unsigned MAX_RETIRE_GAP = 256
) (
  input logic        clk,
  input logic        rst_n,
  input logic [31:0] pc_q,
  input logic        imem_ready,
  input logic        dmem_req,
  input logic        dmem_we,
  input logic [31:0] dmem_addr,
  input logic [31:0] dmem_wdata,
  input logic [3:0]  dmem_wstrb,
  input logic        dmem_ready,
  input logic        stall_all,
  input logic        ld_use,
  input logic        flush_trap,
  input logic        ex_redirect,
  input logic        mem_exc,
  input logic [1:0]  fwd_a_sel,
  input logic [1:0]  fwd_b_sel,
  input logic [1:0]  mem_wb_sel,
  input logic        rvfi_valid,
  input logic [63:0] rvfi_order,
  input logic [4:0]  rvfi_rd_addr,
  input logic [31:0] rvfi_rd_wdata,
  input logic [31:0] rvfi_pc_rdata,
  input logic [31:0] rvfi_pc_wdata,
  input logic        rvfi_trap
);

  // ------------------------------------------------------------ fetch
  // The PC is only ever loaded from aligned sources (reset, mtvec, mepc,
  // aligned branch targets, BTB entries written from aligned targets).
  a_pc_aligned: assert property (@(posedge clk) disable iff (!rst_n)
    pc_q[1:0] == 2'b00)
    else `uvm_error("SVA", $sformatf("PC misaligned: %08h", pc_q))

  // ------------------------------------------------------------ data memory protocol
  // A request that is not accepted must be held stable until it is.
  a_dmem_req_held: assert property (@(posedge clk) disable iff (!rst_n)
    dmem_req && !dmem_ready |=> dmem_req && $stable(dmem_we) && $stable(dmem_addr) &&
                                $stable(dmem_wstrb) && (!dmem_we || $stable(dmem_wdata)))
    else `uvm_error("SVA", "dmem request changed while waiting for ready")

  a_dmem_aligned_addr: assert property (@(posedge clk) disable iff (!rst_n)
    dmem_req |-> dmem_addr[1:0] == 2'b00)
    else `uvm_error("SVA", "dmem address not word aligned")

  a_dmem_wstrb_legal: assert property (@(posedge clk) disable iff (!rst_n)
    dmem_req && dmem_we |-> dmem_wstrb inside {4'b0001, 4'b0010, 4'b0100, 4'b1000,
                                                4'b0011, 4'b1100, 4'b1111})
    else `uvm_error("SVA", $sformatf("illegal store strobe %b", dmem_wstrb))

  // An instruction carrying an exception must never touch memory.
  a_no_mem_access_on_exception: assert property (@(posedge clk) disable iff (!rst_n)
    mem_exc |-> !dmem_req)
    else `uvm_error("SVA", "memory access issued by an excepting instruction")

  // ------------------------------------------------------------ pipeline control
  // A trap is only taken by a non-memory instruction, so it can never coincide
  // with a data-memory stall (the control priority encoder relies on this).
  a_stall_trap_exclusive: assert property (@(posedge clk) disable iff (!rst_n)
    !(stall_all && flush_trap))
    else `uvm_error("SVA", "stall_all and trap flush asserted together")

  // MEM->EX forwarding must never pick a value that is only produced in MEM
  // (load data or CSR read data); the load-use interlock must prevent it.
  a_no_late_forward: assert property (@(posedge clk) disable iff (!rst_n)
    (fwd_a_sel == 2'd1 || fwd_b_sel == 2'd1) |-> mem_wb_sel inside {2'd0, 2'd1})
    else `uvm_error("SVA", "forwarded a load/CSR result from MEM (missing interlock)")

  // Found by coverage hole analysis: while the pipe is frozen by a dmem
  // stall, MEM holds a load/store - never a valid MEM->EX forwarding source.
  a_no_mem_fwd_during_stall: assert property (@(posedge clk) disable iff (!rst_n)
    stall_all |-> fwd_a_sel != 2'd1 && fwd_b_sel != 2'd1)
    else `uvm_error("SVA", "MEM->EX forwarding selected during a data-memory stall")

  // ------------------------------------------------------------ retirement
  a_x0_reads_zero: assert property (@(posedge clk) disable iff (!rst_n)
    rvfi_valid && rvfi_rd_addr == 5'd0 |-> rvfi_rd_wdata == 32'd0)
    else `uvm_error("SVA", "retirement reports a non-zero write to x0")

  a_trap_no_writeback: assert property (@(posedge clk) disable iff (!rst_n)
    rvfi_valid && rvfi_trap |-> rvfi_rd_addr == 5'd0)
    else `uvm_error("SVA", "trapping instruction wrote a register")

  // Control-flow continuity: each retired instruction starts where the
  // previous one said execution would continue. Catches lost or duplicated
  // instructions independently of the reference model.
  logic        seen_retire;
  logic [31:0] last_pc_wdata;
  logic [63:0] last_order;
  int unsigned cycles_since_retire;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      seen_retire <= 1'b0;
      cycles_since_retire <= 0;
    end else begin
      cycles_since_retire <= rvfi_valid ? 0 : cycles_since_retire + 1;
      if (rvfi_valid) begin
        if (seen_retire) begin
          a_pc_continuity: assert (rvfi_pc_rdata == last_pc_wdata)
            else `uvm_error("SVA", $sformatf("PC continuity: expected %08h, retired %08h",
                                             last_pc_wdata, rvfi_pc_rdata))
          a_order_increments: assert (rvfi_order == last_order + 64'd1)
            else `uvm_error("SVA", "rvfi_order did not increment by one")
        end
        seen_retire   <= 1'b1;
        last_pc_wdata <= rvfi_pc_wdata;
        last_order    <= rvfi_order;
      end
      // Bounded liveness: the pipeline never stops retiring (deadlock check)
      a_retire_liveness: assert (cycles_since_retire < MAX_RETIRE_GAP)
        else `uvm_error("SVA", $sformatf("no instruction retired for %0d cycles", MAX_RETIRE_GAP))
    end
  end

  // ------------------------------------------------------------ cover points
  c_stall_and_redirect: cover property (@(posedge clk) disable iff (!rst_n)
    stall_all && ex_redirect);
  c_ld_use_then_stall: cover property (@(posedge clk) disable iff (!rst_n)
    ld_use ##1 stall_all);
  c_trap_with_redirect: cover property (@(posedge clk) disable iff (!rst_n)
    flush_trap && ex_redirect);
  c_fetch_stall_on_redirect: cover property (@(posedge clk) disable iff (!rst_n)
    ex_redirect && !imem_ready);

endmodule : rv32i_core_sva
