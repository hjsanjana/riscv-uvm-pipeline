// -----------------------------------------------------------------------------
// tb_top.sv - top-level testbench: DUT + interfaces + SVA bind + run_test()
// -----------------------------------------------------------------------------
`timescale 1ns/1ps

module tb_top;
  import uvm_pkg::*;
  import rv_tb_pkg::*;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  rv_mem_if   mem_if   (clk);
  rv_rvfi_if  rvfi_if  (clk);
  rv_probe_if probe_if (clk);

  rv32i_core #(
    .RESET_PC    (rv_isa_pkg::BOOT_PC),
    .BTB_ENTRIES (16),
    .BP_ENABLE   (1'b1)
  ) dut (
    .clk             (clk),
    .rst_n           (mem_if.rst_n),
    .imem_req        (mem_if.imem_req),
    .imem_addr       (mem_if.imem_addr),
    .imem_rdata      (mem_if.imem_rdata),
    .imem_ready      (mem_if.imem_ready),
    .dmem_req        (mem_if.dmem_req),
    .dmem_we         (mem_if.dmem_we),
    .dmem_addr       (mem_if.dmem_addr),
    .dmem_wdata      (mem_if.dmem_wdata),
    .dmem_wstrb      (mem_if.dmem_wstrb),
    .dmem_rdata      (mem_if.dmem_rdata),
    .dmem_ready      (mem_if.dmem_ready),
    .rvfi_valid      (rvfi_if.valid),
    .rvfi_order      (rvfi_if.order),
    .rvfi_insn       (rvfi_if.insn),
    .rvfi_trap       (rvfi_if.trap),
    .rvfi_trap_cause (rvfi_if.trap_cause),
    .rvfi_pc_rdata   (rvfi_if.pc_rdata),
    .rvfi_pc_wdata   (rvfi_if.pc_wdata),
    .rvfi_rd_addr    (rvfi_if.rd_addr),
    .rvfi_rd_wdata   (rvfi_if.rd_wdata),
    .rvfi_mem_addr   (rvfi_if.mem_addr),
    .rvfi_mem_rmask  (rvfi_if.mem_rmask),
    .rvfi_mem_wmask  (rvfi_if.mem_wmask),
    .rvfi_mem_rdata  (rvfi_if.mem_rdata),
    .rvfi_mem_wdata  (rvfi_if.mem_wdata)
  );

  assign rvfi_if.rst_n  = mem_if.rst_n;
  assign probe_if.rst_n = mem_if.rst_n;

  // White-box probes (read-only hierarchical references)
  assign probe_if.stall_all     = dut.stall_all;
  assign probe_if.ld_use        = dut.ld_use;
  assign probe_if.ex_redirect   = dut.ex_redirect;
  assign probe_if.flush_trap    = dut.flush_trap;
  assign probe_if.if_bubble     = !mem_if.imem_ready;
  assign probe_if.ex_valid      = dut.idex_q.valid;
  assign probe_if.ex_is_branch  = dut.idex_q.ctrl.is_branch;
  assign probe_if.ex_is_jump    = dut.idex_q.ctrl.is_jal | dut.idex_q.ctrl.is_jalr;
  assign probe_if.ex_take       = dut.ex_take;
  assign probe_if.ex_pred_taken = dut.idex_q.pred_npc != dut.idex_q.pc + 32'd4;
  assign probe_if.fwd_a_sel     = dut.fwd_a_sel;
  assign probe_if.fwd_b_sel     = dut.fwd_b_sel;
  assign probe_if.ex_uses_rs1   = dut.idex_q.ctrl.uses_rs1 && dut.idex_q.rs1 != 5'd0;
  assign probe_if.ex_uses_rs2   = dut.idex_q.ctrl.uses_rs2 && dut.idex_q.rs2 != 5'd0;

  // Protocol / microarchitectural assertions
  rv32i_core_sva u_sva (
    .clk         (clk),
    .rst_n       (mem_if.rst_n),
    .pc_q        (dut.pc_q),
    .imem_ready  (mem_if.imem_ready),
    .dmem_req    (mem_if.dmem_req),
    .dmem_we     (mem_if.dmem_we),
    .dmem_addr   (mem_if.dmem_addr),
    .dmem_wdata  (mem_if.dmem_wdata),
    .dmem_wstrb  (mem_if.dmem_wstrb),
    .dmem_ready  (mem_if.dmem_ready),
    .stall_all   (dut.stall_all),
    .ld_use      (dut.ld_use),
    .flush_trap  (dut.flush_trap),
    .ex_redirect (dut.ex_redirect),
    .mem_exc     (dut.exmem_q.valid && dut.exmem_q.exc),
    .fwd_a_sel   (dut.fwd_a_sel),
    .fwd_b_sel   (dut.fwd_b_sel),
    .mem_wb_sel  (dut.exmem_q.ctrl.wb_sel),
    .rvfi_valid  (rvfi_if.valid),
    .rvfi_order  (rvfi_if.order),
    .rvfi_rd_addr(rvfi_if.rd_addr),
    .rvfi_rd_wdata(rvfi_if.rd_wdata),
    .rvfi_pc_rdata(rvfi_if.pc_rdata),
    .rvfi_pc_wdata(rvfi_if.pc_wdata),
    .rvfi_trap   (rvfi_if.trap)
  );

  initial begin
    mem_if.rst_n     = 1'b0;
    mem_if.imem_ready = 1'b1;
    mem_if.dmem_ready = 1'b1;
    uvm_config_db#(virtual rv_mem_if  )::set(null, "*", "mem_vif",   mem_if);
    uvm_config_db#(virtual rv_rvfi_if )::set(null, "*", "rvfi_vif",  rvfi_if);
    uvm_config_db#(virtual rv_probe_if)::set(null, "*", "probe_vif", probe_if);
    run_test();
  end

`ifdef DUMP_VCD
  initial begin
    string f;
    if (!$value$plusargs("vcd=%s", f)) f = "waves.vcd";
    $dumpfile(f);
    $dumpvars(0, tb_top.dut);
  end
`endif
endmodule : tb_top
