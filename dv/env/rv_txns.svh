// -----------------------------------------------------------------------------
// Transactions
// -----------------------------------------------------------------------------

// One retired (or trapped) instruction as observed at the RVFI port.
class rv_retire_txn extends uvm_sequence_item;
  `uvm_object_utils(rv_retire_txn)

  longint unsigned cycle;
  bit [63:0] order;
  bit [31:0] insn;
  bit        trap;
  bit [31:0] trap_cause;
  bit [31:0] pc_rdata, pc_wdata;
  bit [4:0]  rd_addr;
  bit [31:0] rd_wdata;
  bit [31:0] mem_addr;
  bit [3:0]  mem_rmask, mem_wmask;
  bit [31:0] mem_rdata, mem_wdata;

  function new(string name = "rv_retire_txn");
    super.new(name);
  endfunction

  virtual function string convert2string();
    string s = $sformatf("#%0d pc=%08h insn=%08h %-28s", order, pc_rdata, insn,
                         rvgm_dpi_pkg::rvgm_disasm(insn, pc_rdata));
    if (trap)       s = {s, $sformatf(" TRAP cause=%0d", trap_cause)};
    if (rd_addr)    s = {s, $sformatf(" x%0d<=%08h", rd_addr, rd_wdata)};
    if (mem_rmask)  s = {s, $sformatf(" LD[%08h/%b]=%08h", mem_addr, mem_rmask, mem_rdata)};
    if (mem_wmask)  s = {s, $sformatf(" ST[%08h/%b]<=%08h", mem_addr, mem_wmask, mem_wdata)};
    return s;
  endfunction
endclass : rv_retire_txn


// One accepted data-memory transfer.
class rv_mem_txn extends uvm_sequence_item;
  `uvm_object_utils(rv_mem_txn)

  bit          we;
  bit [31:0]   addr;
  bit [31:0]   wdata;
  bit [3:0]    wstrb;
  bit [31:0]   rdata;
  int unsigned wait_cycles;

  function new(string name = "rv_mem_txn");
    super.new(name);
  endfunction

  virtual function string convert2string();
    return we ? $sformatf("ST %08h <= %08h strb=%b (wait %0d)", addr, wdata, wstrb, wait_cycles)
              : $sformatf("LD %08h => %08h (wait %0d)", addr, rdata, wait_cycles);
  endfunction
endclass : rv_mem_txn
